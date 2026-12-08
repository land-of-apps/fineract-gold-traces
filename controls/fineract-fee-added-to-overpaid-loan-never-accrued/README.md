# Fineract: a fee added to an overpaid working-capital loan is collected and never accrued

<!-- cover:start -->
## At a glance

In Apache Fineract, when a borrower has overpaid a working-capital loan, a fee added afterwards is paid straight out of the overpayment. With accruals recorded on due dates, BASE never books that fee as earned income, because the nightly job skips overpaid loans. The fee is collected but never shows up as accrued fee income. PR 6332 accrues it when it is added. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `f5ff16756`): the fee is stored and paid from the overpayment; `processOnChargeAdded` writes no accrual.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `02b49e20f`): adding the fee to an overpaid loan also runs the closure accruals, so the fee is accrued.

![sequence-head](diagrams/sequence-head.png)

## Reproduce it

```sh
./reproduce.sh            # rebuild both commits and compare the committed recordings
RECORD=1 ./reproduce.sh   # also re-run the tests and re-record
```

Full requirements and steps: [Reproduce the review](#reproduce-the-review).

---
<!-- cover:end -->

track          control, defect on BASE fixed by HEAD; the PR calls itself a feature, the review found the gap blind on BASE
    upstream       apache/fineract
    what it is     Core banking platform: loan and savings products, general ledger, REST API
                   used by banks and microfinance institutions
    stack          Java 25, Spring Boot, JPA, PostgreSQL 16 (MariaDB optional), Gradle 9
                   multi-project, Cucumber end-to-end suite driving the running server over HTTPS
    BASE           f5ff16756   main before the change, first parent of the merge (committed 2026-09-09 19:49 UTC)
    HEAD           02b49e20f   main after the change, the merge commit of pull request 6332 (2026-09-10 15:13 UTC)
    change         5c53d8694   the production and e2e commit (authored 2026-09-04 07:26 UTC)
    issue          FINERACT-2455 "WC - Real-time accrual posting for charges - E2E tests"
    bug documented not as such: the PR is titled as a feature (a real-time accrual switch) and
                   its 361-line feature file asserts the new behavior, the overpaid-loan gap it
                   also closes is not named in title, description or Jira
    bug fixed      10 Sep 2026, pull request 6332, by the added accrueOnClosure call in addCharge
    kind           missing accounting entry: a charge added to an overpaid loan is settled from
                   the overpayment and, in due-date accrual mode, never accrued, because the
                   close-of-business job does not visit overpaid loans
    queue          evlawler/appmap-rules, fineract row 6332

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one
section per stage of the [protocol](../../PROTOCOL.md). The change under review is presented as a
feature, and the defect it happens to close is present on BASE and gone on HEAD. It is the
sixth Fineract case and reuses the rig of the earlier working-capital cases: same container,
same agent, same `appmap.yml`, same server-side recording.

## What the application does

A working-capital loan (`m_wc_loan`) can carry charges (fees and penalties, `m_wc_loan_charge`).
With accrual accounting, each charge is recognized as income by an `ACCRUAL` transaction that
debits Interest/Fee Receivable and credits Fee Income. The site chooses when that happens with
the `charge-accrual-date` configuration: `submitted-date` accrues when the charge is added,
`due-date` leaves it to the close-of-business job (`WC_LOAN_COB`, business step
`ChargeAccrualBusinessStep`) when the due date arrives. If a loan is overpaid when a charge is
added, the charge is settled from the overpayment at once (`fee_paid` on `m_wc_loan_balance`),
and the loan stays `OVERPAID` if the overpayment covers it, or returns to `ACTIVE` if not. The
COB job works over the loans that need processing, and an overpaid loan is not one of them.

## Stage 0: prerequisites, before AppMap

- Build: `./gradlew :fineract-provider:bootJar -x test ...` on both worktrees, `BUILD SUCCESSFUL`
  (93 actionable tasks each).
- The project's own tests: the `fineract-working-capital-loan` module's JUnit tests use mocked
  repositories. The end-to-end suite is Cucumber against a running server and PostgreSQL. The
  PR's own `WorkingCapitalLoanChargeAccrual.feature` depends on the head-only
  `wcl-charge-accrual-time` configuration, so the probe uses only steps and configuration that
  exist on both sides.
- App starts and answers a real request: `Started ServerApplication`, then
  `GET /fineract-provider/api/v1/offices` with `mifos:password` and the tenant header, 200,
  against the `fineract_default` database in the `postgres:16-alpine` container, on all three
  runs (`real request: GET /offices 200`).
- The recorded tests reach the code without mocks: the Cucumber runner speaks HTTPS to the
  boot jar, the boot jar speaks JDBC to PostgreSQL.

All four held, so AppMap was set up. Every recorded run starts from dropped and recreated
`fineract_tenants` and `fineract_default` databases.

## Stage 1: where the change is

The PR adds a `wcl-charge-accrual-time` switch (`EOD` by default, or `real-time`), makes
`processOnChargeAdded` accrue only in real-time mode, renames the COB entry point to
`processChargeAccrualsOnCOB` and has it honour `charge-accrual-date`, and, in four lines of
`WorkingCapitalLoanChargeWritePlatformServiceImpl#addCharge`, calls `accrueOnClosure` after
`processOnChargeAdded`. That last call is the only production change that alters what happens
on a site left at the default configuration: `accrueOnClosure` does something only when the
loan is closed or overpaid, so the question for the probe was what BASE does with a charge added
to an overpaid loan. This knowledge chose BASE and HEAD and the probe's shape, and was used again
only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** The server runs as its own process, so the AppMap Java agent was attached
to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The `appmap.yml`
(`files/appmap.yml`) records the working-capital services and API, the journal entry services,
the loan-account services, API and transaction processors, and the domain packages shallow, with
the agent's built-in HTTP and SQL hooks. Recording mode is per request.

**What was recorded.** The probe feature drives two scenarios, every HTTP request is one
recording, 863 on BASE. The add-charge recording of loan 1 contained the application functions
of the path (`processOnChargeAdded` with its charge parameter, the balance and charge SQL) with
their parameters, not only framework calls.

## Stage 3: apply the change

Same `appmap.yml`, same probe feature, same container image and agent on HEAD. 848 recordings
(the difference is in the suite's one-time seeding of products and GL accounts on a fresh
database, the probe's own requests are the same on both sides).

## Stage 4: review the drift and the coverage

The diff is +467/-23 over 10 files, 361 of them the PR's feature. The changed symbols reached
by recordings: `processOnChargeAdded` on both sides in every add, `processDueDateAccruals`
(BASE) and `processChargeAccrualsOnCOB` (HEAD) in every COB day of an active loan,
`accrueOnClosure` and `processClosureAccruals` in every overpaying repayment on both sides and,
on HEAD only, in the add. The add requests differ between the sides at exactly that point
(`files/tree.py` on the recordings), the COB and repayment requests do not.

## Stage 5: go deep on that area, on both branches

`files/ChargeAddedToOverpaidLoanProbe.feature` has two scenarios in the project's step
vocabulary, both under `charge-accrual-date=due-date`, the mode in which the add itself is not
supposed to accrue. Probe 1: 9000 disbursed on 1 September 2028, 9100 repaid on 5 September
(overpaid by 100), a 40 fee due 20 September added the same day, status still `OVERPAID`, COB on
21 and 22 September, then the assertion that an `ACCRUAL` transaction with its two journal
entries exists for the fee. Probe 2, the control: overpaid by 30, the same 40 fee, the loan
returns to `ACTIVE`, COB walk to 21 October, the same assertion on the due date.

BASE: `2 scenarios (1 passed, 1 failed)`, probe 1 at the `ACCRUAL` journal check (`Expected: 2,
Actual: 0`), probe 2 green (`files/evidence/base-probe.log`). HEAD: `2 scenarios (2 passed)`
(`head-probe.log`).

The rows read from PostgreSQL after the run
(`files/evidence/{base,head}-loans-transactions-balances-journal.txt`): on BASE loan 1 has two
transactions, no accrual, `fee_paid 40`, `overpayment_amount 60`, and no Fee Income or
receivable journal entries. On HEAD it has the type 10 accrual of 40 on 5 September, Interest/Fee
Receivable debit 40 and Fee Income credit 40. Loan 2 has the accrual of 20 October on both
sides. Status, balance and the other rows are the same on both.

## Stage 6: compare and review

The two add-charge trees (`files/evidence/{base,head}-trees.txt`) share
`POST /working-capital-loans/1/charges → processOnChargeAdded(charge=...)` and diverge there:

    BASE  processOnChargeAdded(charge=...)                                       144 events, 200

    HEAD  processOnChargeAdded(charge=...)
          accrueOnClosure(closingDate=2028-09-05)
            processClosureAccruals(closingDate=2028-09-05)
              WorkingCapitalLoanTransaction#accrual(amount=40.0, transactionDate=2028-09-05)
                                                                                  226 events, 200

The COB recordings of 21 and 22 September on the overpaid loan are 74 events and one `m_wc_loan`
select on both sides, no accrual service call, against 294 events and a
`process...Accruals(businessDate=...)` call for the active loan on 5 September.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change.
Intended behaviour confirmed. No unintended change. No security decision on the path. One
observation on both sides noted and not filed (the settlement from the overpayment posts no
journal entry).

**Which stage made the bug visible.** Stage 1 named the condition (a charge added while
overpaid), stage 5 showed it. The BASE baseline recorded the add faithfully and nothing in it
says a 200 with no accrual is wrong. The probe, asserting in the project's own words that a
collected fee has an accrual, failed on BASE and passed on HEAD, and the COB recordings on the
overpaid loan showed why nothing catches up later.

**Not an artifact of tracing.** The same probe with the server started by plain `java -jar`,
no agent, no recording written: BASE `2 scenarios (1 passed, 1 failed)`, the same message, the
same rows (`files/evidence/base-noagent-probe.log`,
`base-noagent-loans-transactions-balances-journal.txt`). The BASE failure is an assertion on the
API response, not on a trace.

## What the environment could not show

One product, one charge type, one accrual mode, PostgreSQL only. Submitted-date mode accrues on
add on both sides and was not probed. The `real-time` switch the PR is named for exists on HEAD
only and was left at its default, so the PR's own feature file was not run. The refund of the
remaining overpayment was not exercised.

## Tool limitations met

- Server-side recording again: the gold-traces engine's `check --record` cannot drive a
  separately started server, so record, tree and coverage were run by hand.
- Request recordings do not carry the query string, so recordings are identified by the
  application methods they run (`files/tree.py`).
- The Java agent records public methods of the configured packages, so the private
  `createChargeAccrualIfMissing` and `isAlreadyAccrued` are seen through the
  `WorkingCapitalLoanTransaction#accrual` call they make.

## What is in this folder

    REVIEW.md                   the AppMap behavioral review, findings first
    reproduce.sh                unattended: preflight, fresh database, both revisions built, started under
                                the agent, real request, probe, database rows per loan and request trees
                                per side (AGENT=0 for the no-agent control)
    bin/preflight.sh            dependency check run first by reproduce.sh
    files/appmap.yml            the recorder configuration
    files/ChargeAddedToOverpaidLoanProbe.feature   the stage 5 feature
    files/manifest.yaml         gold-trace entries for the add, the overpaying repayment and the COB runs
    files/tree.py               prints the charge-accrual calls of every recording that ran them
    files/traces/{base,head}/   sanitized recordings (authorization header redacted): the 9100 repayment,
                                the 40 fee add and one post-due-date COB of loan 1, the COB walk of loan 2
    files/evidence/             probe output on both sides and with no agent, loan, balance, transaction
                                and journal rows per loan, trees, dated 2026-09-22

Nothing here is sent to the upstream project. The feature file and configuration are added on
top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 25 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-fee-added-to-overpaid-loan-never-accrued
    ./reproduce.sh

Expected: BASE `2 scenarios (1 passed, 1 failed)`, `Expected: 2, Actual: 0` on the `ACCRUAL` of
5 September, loan 1 with two transactions and no Fee Income row, the add tree ending at
`processOnChargeAdded`. HEAD `2 scenarios (2 passed)`, a type 10 row of 40 on loan 1, Fee Income
credit 40, the add tree continuing into `accrueOnClosure` and `accrual(amount=40.0)`. Then
`AGENT=0 ./reproduce.sh` for the same BASE pass/fail and rows with no agent.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
