# Fineract: a re-aged loan reports all of its future fixed interest as accrued on day one

<!-- cover:start -->
## At a glance

Apache Fineract's loan summary shows how much interest has built up but is not yet due. For a re-aged loan with fixed interest, BASE put the whole fixed interest of every future installment into that figure from the day of the re-age, instead of only the part that had elapsed. PR 6417 scales each period's fixed interest by the days elapsed. **Data integrity, money, web requests.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `02b49e20f`): the summary sums each future period's fixed interest whole.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `4b95e9d5f`): `calculateFixedInterestTillDate` scales each period's fixed interest by the days elapsed.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, known defect, HEAD is the fix; the review found it blind on BASE
    upstream       apache/fineract
    what it is     Core banking platform: loan and savings products, general ledger, REST API
                   used by banks and microfinance institutions
    stack          Java 25, Spring Boot, JPA, PostgreSQL 16 (MariaDB optional), Gradle 9
                   multi-project, Cucumber end-to-end suite driving the running server over HTTPS
    BASE           02b49e20f   main before the fix, first parent of the merge (committed 2026-09-10 15:13 UTC)
    HEAD           4b95e9d5f   main after the fix, the merge commit of pull request 6417 (2026-09-11 14:03 UTC)
    fix            b20325cd3   the production commit (authored 2026-09-08 09:43 UTC), 228cbb47b its e2e steps
    issue          FINERACT-2807 "Fix fixed interest scaling when in the middle of period"
    bug documented 8 Sep 2026, in the pull request title
    bug fixed      11 Sep 2026, pull request 6417
    kind           wrong arithmetic in a reported figure: the "unpaid payable not due interest"
                   bucket of a re-aged equal-amortization loan holds the fixed interest of every
                   future installment from the re-age day instead of the part elapsed so far
    queue          evlawler/appmap-rules, fineract row 6417

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one
section per stage of the [protocol](../../PROTOCOL.md). The change under review is a fix, so the
defect is present on BASE and gone on HEAD. It is the fourth Fineract case and reuses the rig
of [fineract-charged-off-loan-accepts-discount-fee](../fineract-charged-off-loan-accepts-discount-fee/)
(whose BASE is this case's HEAD): same container, same agent, same `appmap.yml`, same
server-side recording.

## What the application does

A progressive loan (`m_loan`, advanced payment allocation) computes interest from a saved
schedule model (`m_loan_progressive_model`, JSON) rather than from the schedule rows. When
the borrower falls behind, the loan can be re-aged: the outstanding amounts are spread over a
new set of installments, and with `reAgeInterestHandling
EQUAL_AMORTIZATION_PAYABLE_INTEREST` the interest outstanding at that moment becomes a fixed
amount per new period (`RepaymentPeriod.fixedInterest`) instead of being recomputed from
the balance. `GET /loans/{id}` returns a `summary` with, among two dozen figures,
`totalUnpaidPayableNotDueInterest`: the interest of the current period that has accrued up
to the business date but is not yet due. `ProgressiveLoanSummaryDataProvider` computes it by
asking `ProgressiveEMICalculator#getOutstandingAmountsTillDate(model, businessDate)` for the
outstanding interest of the periods not yet due, and the close-of-business job posts a daily
accrual transaction for the same interest underneath.

## Stage 0: prerequisites, before AppMap

- Build: `./gradlew :fineract-provider:bootJar -x test ...` on both worktrees, green.
- The project's own tests: module tests are JUnit with mocked repositories. The end-to-end
  suite is Cucumber against a running server and PostgreSQL. The re-age scenario the PR
  amends (`LoanReAgingAccrualsEqualAmortization.feature` UC1, the project's own, with the PR's five
  checks added) is the first scenario of the probe and runs green on HEAD.
- App starts and answers a real request: `Started ServerApplication`, then
  `GET /fineract-provider/api/v1/offices` with `mifos:password` and the tenant header, 200,
  against the `fineract_default` database in the `postgres:16-alpine` container, on all three
  runs (`real request: GET /offices 200`).
- The recorded tests reach the code without mocks: the Cucumber runner speaks HTTPS to the
  boot jar, the boot jar speaks JDBC to PostgreSQL.

All four held, so AppMap was set up. Environment facts that would have read as findings
otherwise: the business-date API refuses `POST /businessdate` with 403
`business.date.is.not.enabled` until `PUT /configurations/name/enable-business-date` has been
sent (the Cucumber suite does this in its own setup), and a day-by-day walk made on a
database that a previous run had already walked showed stale numbers, so every recorded run
starts from a dropped and recreated database.

## Stage 1: where the bug is

The pull request title says it: fixed interest is not scaled when the business date is in the
middle of a period. Before it, `getOutstandingAmountsTillDate(model, targetDate)` copied the
model, computed the rate factors up to the target date and summed the outstanding interest
of the not-yet-due periods; a period's fixed interest is a constant, so it went into the sum
whole from the period's first day. The fix adds an overload with a `fixedInterestTillDate`
flag, `scaleFixedInterestTillDate`, which replaces each period's fixed interest with
`RepaymentPeriod#calculateFixedInterestTillDate(targetDate)` (elapsed days over period length,
0 before the period starts, whole at or after its due date), and the summary provider passes
`true`. The rest of the diff is a `RepaymentPeriodTest`, a Feign reconciliation test and four
Cucumber steps in two features.

This knowledge chose BASE and HEAD and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** The server runs as its own process, so the AppMap Java agent was
attached to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The
`appmap.yml` (`files/appmap.yml`) records the loan-account services, API and transaction
processors, the progressive calculator (`loanproduct.calc`, where the changed symbols live),
and the domain and schedule packages shallow, with the agent's built-in HTTP and SQL hooks.
Recording mode is per request.

**What was recorded.** The probe feature (below) drives two scenarios, then `reproduce.sh`
walks the business date on the second loan; every HTTP request is one recording, 915 on
BASE. The first `GET /loans/1` recording inspected contained the application functions of
the summary path (`retrieveOne`, `resolveLoanSummaryDataProvider`,
`computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod`, `retrieveRepaymentSchedule`)
with their parameters and return values, not only framework calls; the re-age-day
recordings add `getSavedModel`, `recalculateInterestForDate` and `getOutstandingAmountsTillDate`.

## Stage 3: apply the change

Same `appmap.yml`, same probe feature, same walk, same container image and agent on HEAD. 930
recordings (the extra requests are the 16 March, 25 March, 1 May and 2 September checks that
scenario 1 reaches only on HEAD).

## Stage 4: review the drift and the coverage

The diff is +325/-14 over 8 files, about 60 lines of production code. The changed symbols
reached by recordings: `getOutstandingAmountsTillDate` on both sides (one call per summary
read, the two-argument form on BASE, the three-argument form on HEAD),
`calculateFixedInterestTillDate` on HEAD only (six calls per read, one per repayment period).
`prorateFixedInterest` is private and does not appear as a call. The summary request differs
between the sides at exactly one point (`files/tree.py` on the recordings): the return value
of `getOutstandingAmountsTillDate` and, above it, of the summary method.

## Stage 5: go deep on that area, on both branches

`files/FixedInterestTillDateProbe.feature` has two scenarios in the project's step vocabulary.
Scenario 1 is the project's UC1 as amended by the PR: disburse 100.00 on 1 January 2024, pay
the first installment on 1 February, run COB to 15 March, re-age into six monthly
installments from 1 April with equal-amortization payable interest, then
`Then Loan has 0.0 total unpaid payable not due interest` on 15 March and 0.01, 0.07, 0.0,
0.0 on 16 March, 25 March, 1 May and 2 September after COB. Scenario 2 is the same loan up to
the re-age and no further, so that a day-by-day read can be made on it afterwards without a
step in the way.

BASE: `2 scenarios (1 passed, 1 failed)`, scenario 1 at the first check, `Actual amount is:
0.71 - But expected amount is: 0.0`, the four later checks skipped
(`files/evidence/base-probe.log`). HEAD: `2 scenarios (2 passed)`, `81 steps (81 passed)`
(`head-probe.log`).

The walk on loan 2 (`files/evidence/{base,head}-loan2-summary-by-date.txt`): eleven business
dates from 15 March to 2 May, COB before each read from 16 March on. BASE 0.71 every day of the
first period, 0.59 from 1 April, 0.47 from 1 May. HEAD 0, 0.01, 0.01, 0.04, 0.07, 0.11, 0, 0,
0.06, 0, 0. The other summary figures are identical on both sides on every date. The
transaction rows from 14 March (29: daily accruals of 0.01, the re-age of 84.28 with 0.71
interest, the accrual adjustment of 0.69) and the nine schedule rows (fixed interest 0.12 x 5
and 0.11 on installments 4 to 9) are the same on both sides apart from ids
(`*-loan2-transactions-and-schedule.txt`).

## Stage 6: compare and review

The two 16 March trees (`files/evidence/{base,head}-summary-trees.txt`) share
`GET /loans/2 → computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod(businessDate=2024-03-16)
→ getSavedModel (2 SQL) → recalculateInterestForDate` and diverge there:

    BASE  getOutstandingAmountsTillDate(targetDate=2024-03-16)
            -> OutstandingDetails(outstandingPrincipal=EUR 83.57, outstandingInterest=EUR 0.71)
          summary -> 0.710000                                      2498 events, 200

    HEAD  getOutstandingAmountsTillDate(targetDate=2024-03-16, fixedInterestTillDate=true)
            RepaymentPeriod#calculateFixedInterestTillDate(targetDate=2024-03-16) -> EUR 0.01
            RepaymentPeriod#calculateFixedInterestTillDate(targetDate=2024-03-16) -> EUR 0.00  (five more)
            -> OutstandingDetails(outstandingPrincipal=EUR 83.57, outstandingInterest=EUR 0.01)
          summary -> 0.010000                                      2524 events, 200

On 1 May HEAD's six calls return 0.12, 0.12, 0.00, 0.00, 0.00, 0.00 (the two periods now due,
whole) and the summary is 0; BASE returns 0.47, the four periods still to come.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change.
Intended behaviour confirmed. No unintended change. No security decision on the path.

**Which stage made the bug visible.** Stage 5. The BASE baseline recorded the summary
faithfully and nothing in it says 0.71 is wrong; the number is a plausible one (it is the
loan's interest outstanding). The probe, asserting the intended value in the project's own
words on the re-age day, failed on BASE and passed on HEAD, and the day-by-day walk turned
"0.71 instead of 0" into "the bucket holds every future installment's fixed interest and
steps down only on due dates".

**Not an artifact of tracing.** The same probe and walk with the server started by plain
`java -jar`, no agent, no recording written: BASE `2 scenarios (1 passed, 1 failed)`, the same
message, the same eleven numbers (`files/evidence/base-noagent-probe.log`,
`base-noagent-loan2-summary-by-date.txt`). The BASE failure is an assertion on the API
response, not on a trace.

## What the environment could not show

One product, one re-age shape, PostgreSQL only. The PR's `LoanReAmortizationAccruals`
scenario was not recorded. The investor module's use of the same summary method when pricing a
loan transfer was found in the source and not exercised. How many re-aged loans in a real
portfolio use equal-amortization interest is not measured here.

## Tool limitations met

- Server-side recording again: the gold-traces engine's `check --record` cannot drive a
  separately started server, so record, tree and coverage were run by hand.
- Request recordings do not carry the query string, and the walk's reads are `curl`, not
  steps, so a recording is identified by the `businessDate` parameter of the summary call
  (`files/tree.py`).
- The Java agent records public methods only, so `prorateFixedInterest` is seen through the
  return value of `calculateFixedInterestTillDate`.
- Scenario 1 cannot complete on both sides: the fix changes the outcome of its first check,
  so the four later checks are recorded on HEAD only, and the walk on scenario 2 supplies the
  matching BASE reads.

## What is in this folder

    REVIEW.md                   the AppMap behavioral review, findings first
    reproduce.sh                unattended: preflight, fresh database, both revisions built, started under
                                the agent, real request, probe, day-by-day walk, database rows and summary
                                trees per side (AGENT=0 for the no-agent control)
    bin/preflight.sh            dependency check run first by reproduce.sh
    files/appmap.yml            the recorder configuration
    files/FixedInterestTillDateProbe.feature   the stage 5 feature
    files/manifest.yaml         gold-trace entries for the summary reads
    files/tree.py               prints the summary-calculation calls of one GET /loans/{id} recording
    files/traces/{base,head}/   sanitized recordings (authorization header redacted): the runner's
                                15 March summary of loan 1, and the walk's 15 March, 16 March, 25 March,
                                1 April and 1 May summaries of loan 2
    files/evidence/             probe output on both sides and with no agent, the day-by-day summaries,
                                transaction and schedule rows, tree excerpts, dated 2026-09-22

Nothing here is sent to the upstream project. The feature file and configuration are added on
top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 25 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one
    ./reproduce.sh

Expected: BASE `2 scenarios (1 passed, 1 failed)`, `Actual amount is: 0.71`, walk 0.71 on
every day to 31 March, tree ending in `getOutstandingAmountsTillDate(targetDate=...)` with
`outstandingInterest=EUR 0.71`. HEAD `2 scenarios (2 passed)`, walk 0, 0.01, 0.01, 0.04, 0.07,
0.11, 0, 0, 0.06, 0, 0, tree with six `calculateFixedInterestTillDate` calls. Then
`AGENT=0 ./reproduce.sh` for the same BASE pass/fail and numbers with no agent.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
