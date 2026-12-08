# Fineract: a discount fee adjusted below its realized income, then charged off or written off, keeps the excess income

<!-- cover:start -->
## At a glance

In Apache Fineract a working-capital loan's discount fee is booked as deferred revenue and released to income as the borrower repays. If the fee is then adjusted down below the income already released, and the loan is charged off or written off before the nightly close-of-business job, BASE never takes the excess income back: income stays overstated and the liability goes negative. PR 6434 (FINERACT-2455) makes the final settlement correct it. **Data integrity, money, SQL.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `cb6195f61`): the charge-off runs the final amortization, which finds nothing to add and returns without correcting the excess income.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `6689f02bc`): the final amortization books an adjustment that reverses the excess income and posts its journal entries.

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
    BASE           cb6195f61   main before the fix, first parent of the merge (committed 2026-09-16 08:56 UTC)
    HEAD           6689f02bc   main after the fix, the merge commit of pull request 6434 (2026-09-16 09:01 UTC)
    fix            645fa7ad8   the production and e2e commit (authored 2026-09-15 10:23 UTC)
    issue          FINERACT-2455 "WC - Discount fee adjustment followed by charge-off or write-off
                   before the next COB strands the income correction"
    bug documented 15 Sep 2026, in the pull request title
    bug fixed      16 Sep 2026, pull request 6434
    kind           missing accounting correction: when a working-capital loan's discount fee is
                   adjusted below the income already realized from it and the loan is then charged
                   off or written off before the next COB, the excess stays as income, a liability
                   account keeps a debit on a closed loan and the loss is understated
    queue          evlawler/appmap-rules, fineract row 6434

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one
section per stage of the [protocol](../../PROTOCOL.md). The change under review is a fix, so the
defect is present on BASE and gone on HEAD. It is the fifth Fineract case and reuses the rig
of [fineract-charged-off-loan-accepts-discount-fee](../fineract-charged-off-loan-accepts-discount-fee/)
(PR 6431, three merges earlier on the same working-capital module): same container, same
agent, same `appmap.yml`, same server-side recording.

## What the application does

A working-capital loan (`m_wc_loan`) can carry a discount fee: an amount the lender keeps from
the disbursement and books to a Deferred Interest Revenue liability, then amortizes into
Interest Income as the borrower repays principal (`DISCOUNT_FEE_AMORTIZATION` transactions,
posted by repayments and by the close-of-business job). The fee can later be adjusted down
(`DISCOUNT_FEE_ADJUSTMENT`), which shrinks the pool the loan may earn from. When the loan ends
early, by charge-off or write-off, `WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#
processFinalDiscountFeeAmortization` is meant to settle the pool: whatever is left unamortized
is recognized or, if too much was recognized, taken back. `GET /working-capital-loans/{id}`
reports `discount`, `realizedIncome` and `unrealizedIncome` from the balance row
(`m_wc_loan_balance`), and every transaction posts journal entries (`acc_gl_journal_entry`).

## Stage 0: prerequisites, before AppMap

- Build: `./gradlew :fineract-provider:bootJar -x test ...` on both worktrees, `BUILD SUCCESSFUL`.
- The project's own tests: the `fineract-working-capital-loan` module's JUnit tests pass on
  BASE; they use mocked repositories. The end-to-end suite is Cucumber against a running
  server and PostgreSQL. The four scenarios the PR adds (UC54, UC55, UC56, UC30) are
  the first four of the probe and run green on HEAD.
- App starts and answers a real request: `Started ServerApplication`, then
  `GET /fineract-provider/api/v1/offices` with `mifos:password` and the tenant header, 200,
  against the `fineract_default` database in the `postgres:16-alpine` container, on all three
  runs (`real request: GET /offices 200`).
- The recorded tests reach the code without mocks: the Cucumber runner speaks HTTPS to the
  boot jar, the boot jar speaks JDBC to PostgreSQL.

All four held, so AppMap was set up. Every recorded run starts from dropped and recreated
`fineract_tenants` and `fineract_default` databases (the 6417 case showed stale rows from a
previous walk read as numbers).

## Stage 1: where the bug is

The pull request title says it. Before it, `processFinalDiscountFeeAmortization` recognized
what was left of the pool when the loan ended and had no branch for a pool that had already
been over-recognized; the correction for an adjustment was left to the next COB, which a
terminal transaction on the same day pre-empts. The fix introduces
`restateFinalDiscountFeeAmortization`: net pool (fee minus adjustments) against net amortized,
a positive delta becomes a final `DISCOUNT_FEE_AMORTIZATION`, a negative one a final
`DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT`, existing linked corrections are reused, reversed or
revived, and realized income is recalculated from the transactions. The accounting processor
gains the adjustment direction with `routeToExpense` (loss account on charge-off, written-off
expense on write-off). Two Cucumber features gain the four scenarios.

This knowledge chose BASE and HEAD and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** The server runs as its own process, so the AppMap Java agent was
attached to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The
`appmap.yml` (`files/appmap.yml`) records the working-capital services and API, the journal
entry services, the loan-account services, API and transaction processors, and the domain
packages shallow, with the agent's built-in HTTP and SQL hooks. Recording mode is per request.

**What was recorded.** The probe feature drives six scenarios; every HTTP request is one
recording, 1046 on BASE. The charge-off recording of loan 5 contained the application
functions of the path (`chargeOff` on the write service and the transaction,
`processFinalDiscountFeeAmortization`) with their parameters and return values, not only
framework calls.

## Stage 3: apply the change

Same `appmap.yml`, same probe feature, same container image and agent on HEAD. 1092
recordings (the extra requests are the steps after the first failing assertion that only HEAD
reaches in the PR's four scenarios).

## Stage 4: review the drift and the coverage

The diff is +224/-119 over 5 Java files plus two features. The changed symbols reached by
recordings: `processFinalDiscountFeeAmortization` on both sides, in every charge-off and
write-off; `discountFeeAmortizationAdjustment`, `postJournalEntriesForDiscountFeeAmortizationAdjustment`
and `recalculateRealizedIncome` on HEAD only, under it. The terminal requests differ between
the sides at exactly that point (`files/tree.py` on the recordings); the 995 adjustment
request itself is the same on both.

## Stage 5: go deep on that area, on both branches

`files/DiscountFeeAdjustmentBeforeTerminalProbe.feature` has six scenarios in the project's
step vocabulary. Scenarios 1 to 4 are the PR's own (UC54 same-day adjustment then charge-off,
UC55 undo of the adjustment on the charged-off loan, UC56 backdated adjustment on a charged-off
loan, UC30 same-day adjustment then write-off), each continuing through a later COB, an undo
or a closing repayment. Scenarios 5 and 6 are the probe: the same loan (9000 disbursed on 1
January 2026, 1000 discount fee, 50 repaid on 2 January, COB on 3 January amortizing 9.61, 995
adjustment on 4 January), charged off (loan 5) or written off (loan 6) on 4 January, one COB on
4 February, then `Then Working capital loan account has the correct data` with `realizedIncome
5.0`, so that the stored state after the terminal transaction alone can be read without a
later step changing it.

BASE: `6 scenarios (6 failed)`, `151 steps (108 passed, 37 skipped, 6 failed)`, the PR's
scenarios at the first `DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT` journal check (`Expected: 2,
Actual: 0`), the probe scenarios at `realizedIncome` (`expected 5.0, but was 9.61`)
(`files/evidence/base-probe.log`). HEAD: `6 scenarios (6 passed)`, `151 steps (151 passed)`
(`head-probe.log`).

The rows read from PostgreSQL after the run (`files/evidence/{base,head}-loans-transactions-balances-journal.txt`):
on BASE loans 5 and 6 end at the charge-off or write-off row, keep
`realized_income_from_discount_fee 9.61` and hold Deferred Interest Revenue at a 4.61 debit
with the loss at 8955; on HEAD each has one more row, type 47 for 4.61, realized income 5.00,
deferred revenue 0 and the loss at 8959.61. Fee, adjustment, principal and principal paid are
the same on both sides.

## Stage 6: compare and review

The two charge-off trees (`files/evidence/{base,head}-terminal-trees.txt`) share
`POST /working-capital-loans/5/transactions → chargeOff(loanId=5) → WorkingCapitalLoanTransaction#chargeOff(amount=8955.00)
→ processFinalDiscountFeeAmortization()` and diverge there:

    BASE  processFinalDiscountFeeAmortization()                       196 events, 200

    HEAD  processFinalDiscountFeeAmortization()
            WorkingCapitalLoanTransaction#discountFeeAmortizationAdjustment(amount=4.610000, transactionDate=2026-01-04)
            ...AccountingProcessorForWorkingCapitalLoan#postJournalEntriesForDiscountFeeAmortizationAdjustment(routeToExpense=true)
            WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#recalculateRealizedIncome()
                                                                       270 events, 200

The write-off trees are the same shape (256 vs 330 events).

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change.
Intended behaviour confirmed. No unintended change. No security decision on the path.

**Which stage made the bug visible.** Stage 5. The BASE baseline recorded the charge-off
faithfully and nothing in it says a 200 with no correction is wrong. The probe, asserting the
intended realized income in the project's own words after the terminal transaction, failed on
BASE and passed on HEAD, and the database rows turned "9.61 instead of 5" into "the liability
account keeps a debit on a closed loan and the loss is short by the same amount".

**Not an artifact of tracing.** The same probe with the server started by plain `java -jar`,
no agent, no recording written: BASE `6 scenarios (6 failed)`, the same messages, the same
rows (`files/evidence/base-noagent-probe.log`,
`base-noagent-loans-transactions-balances-journal.txt`). The BASE failure is an assertion on
the API response, not on a trace.

## What the environment could not show

One product, one loan shape, one repayment before the adjustment, PostgreSQL only. The
positive final correction (pool above realized income after an undo, 990.39 in UC55) runs on
HEAD only, since BASE fails earlier in that scenario. The COB job is not a request and is seen
only through the rows it leaves.

## Tool limitations met

- Server-side recording again: the gold-traces engine's `check --record` cannot drive a
  separately started server, so record, tree and coverage were run by hand.
- Request recordings do not carry the query string, so the four `POST .../transactions` of a
  loan are told apart by the handler class each one runs (`files/tree.py`).
- The Java agent records public methods of the configured packages, so the private
  `ensureFinalCorrection` and `reverseLiveCorrections` are seen through the transaction and
  accounting calls they make.
- The PR's scenarios cannot complete on both sides: the fix changes the outcome of their first
  check, so their later steps are recorded on HEAD only, and the two probe scenarios supply
  the matching BASE state.

## What is in this folder

    REVIEW.md                   the AppMap behavioral review, findings first
    reproduce.sh                unattended: preflight, fresh database, both revisions built, started under
                                the agent, real request, probe, database rows per loan and terminal
                                request trees per side (AGENT=0 for the no-agent control)
    bin/preflight.sh            dependency check run first by reproduce.sh
    files/appmap.yml            the recorder configuration
    files/DiscountFeeAdjustmentBeforeTerminalProbe.feature   the stage 5 feature
    files/manifest.yaml         gold-trace entries for the adjustment, charge-off and write-off requests
    files/tree.py               prints the correction-path calls of one POST .../transactions recording
    files/traces/{base,head}/   sanitized recordings (authorization header redacted): the 995 adjustment
                                and the charge-off of loan 5, the write-off of loan 6
    files/evidence/             probe output on both sides and with no agent, loan, balance, transaction
                                and journal rows per loan, tree excerpts, dated 2026-09-22

Nothing here is sent to the upstream project. The feature file and configuration are added on
top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 25 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction
    ./reproduce.sh

Expected: BASE `6 scenarios (6 failed)`, `but was: [..., "9.61", ...]`, loans 5 and 6 with no
type 47 row and Deferred Interest Revenue 4.61, trees ending at
`processFinalDiscountFeeAmortization()`. HEAD `6 scenarios (6 passed)`, a type 47 row of 4.61
on each, Deferred Interest Revenue 0, trees with `discountFeeAmortizationAdjustment(amount=4.610000)`.
Then `AGENT=0 ./reproduce.sh` for the same BASE pass/fail and rows with no agent.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
