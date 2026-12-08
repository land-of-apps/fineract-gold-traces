# Fineract: A charged-off loan owed 505.54 in its summary and 455.54 in its ledger

<!-- cover:start -->
## At a glance

Apache Fineract keeps a loan's summary row (what every report and statement reads) in step with its transaction ledger. On BASE, when a second tranche was disbursed and the loan charged off the same day, the charge-off left out that morning's down-payment installment. The summary then said the loan owed 505.54 while its own ledger said 455.54, and the general ledger wrote off a different principal again. PR 6444 keeps that installment. **Data integrity, money, SQL.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `d8e9014df`): the charge-off asks for the installments up to the transaction date and gets 3, missing that day's down-payment installment; the summary is rebuilt from them.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `fc04c6095`): the same call returns all 4 installments, so the summary agrees with the ledger.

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
    what it is     Core banking platform: loan and savings products, repayment schedules,
                   general ledger, REST API used by banks and microfinance institutions
    stack          Java 25, Spring Boot, JPA, PostgreSQL 16 (MariaDB optional), Gradle 9
                   multi-project, Cucumber end-to-end suite driving the running server over HTTPS
    BASE           d8e9014df   main before the fix, the commit the pull request was built on
                              (committed 2026-09-14 17:14 UTC)
    HEAD           fc04c6095   main after the fix, the merge commit of pull request 6444
                              (committed 2026-09-15 12:05 UTC)
    fix            0a14bccb5   the pull request's single commit (authored 2026-09-15 09:34 UTC)
    issue          FINERACT-2790 "Fix negative balance on accelerated-maturity charge-off"
    bug documented 14 Sep 2026, when the project committed a scenario asserting the wrong
                   figure with a comment calling it "the current behaviour, not the intended one"
    bug fixed      15 Sep 2026, pull request 6444
    kind           incorrect persisted data: the loan summary row disagrees with the loan's own
                   transaction ledger and with the general ledger by 50.00, in two directions

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md). It is written as the review
the pull request would have received before merge, and it is also posted as real review
comments on a mirror of the pull request,
[evlawler/goldtrace-foresight#16](https://github.com/evlawler/goldtrace-foresight/pull/16).
This README records how it was produced, one section per stage of the
[protocol](../../PROTOCOL.md). Unlike most cases in this repository the change under review
is a fix, so the defect is present on BASE and gone on HEAD, and the stages are read in that
direction.

## What the application does

A Fineract loan is a schedule of installments, each with a due date, principal and interest.
Money moves through transactions: disbursements, repayments, down payments, charge-offs.
Three records describe the same loan and are supposed to agree. The repayment schedule
(`m_loan_repayment_schedule`) says what is due and when. The transaction ledger
(`m_loan_transaction`) says what happened, each row with the running balance after it. The
general ledger (`acc_gl_journal_entry`) posts every transaction to accounts. A fourth, the
summary row on `m_loan`, is derived from the others after every transaction and is the row
every report, statement and API summary reads: principal outstanding, total outstanding,
overpaid amount.

A progressive loan can be disbursed in tranches, can take an automatic down payment on each
tranche, and can be charged off with "accelerated maturity", which collapses every future
installment into one ending on the charge-off date and rebuilds the schedule.

## Stage 1: where the bug is

When a second tranche is disbursed and the loan is charged off the same day, the charge-off
rebuilds the schedule from the installments up to the transaction date. On BASE that set
excludes the zero-length down-payment installment created that morning for the second
tranche, because its `fromDate`, `dueDate` and the transaction date are all equal and the
selection used a strict comparison. The 50.00 down payment that was paid against it has no
installment to belong to, so the summary books it as a 50.00 overpayment while also
reporting principal outstanding 500.00 and total outstanding 505.54. The transaction ledger
on the same loan ends at 455.54 and the general ledger writes off 450.00 of principal. The
fix keeps that installment in the set. The project knew: the end-to-end scenario committed
the day before the fix asserts a `-150.0` balance on installment 3 with a comment saying it is
the current behaviour, not the intended one, and the fix changes the assertion.

This knowledge chose BASE and HEAD and was used again only at stage 6 to judge the result.
The stages below were run as the reviewer of pull request 6444 would run them, from its
description, its diff and the project's own tests, without reading the fix for the answer.

## Stage 2: the baseline on BASE

**The project's own tests.** The module tests of `fineract-provider` and
`fineract-progressive-loan` are JUnit with mocked repositories and do not reach a running
server or a database. The end-to-end suite (`fineract-e2e-tests-runner`) is Cucumber driving
a separately started server over HTTPS against PostgreSQL, and it is the only place the loan
lifecycle runs end to end. The scenario the pull request edits,
`LoanReAgingEqualAmortization-Part3.feature` UC6, is green on BASE.

**Recording depth.** The application runs as its own process, so the AppMap Java agent was
attached to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The
`appmap.yml` (`files/appmap.yml`) records the loan-account subsystem: the transaction
processors, the services, the schedule package and the API resources under
`org.apache.fineract.portfolio.loanaccount`, with the domain package shallow, and relies on the agent's built-in hooks for HTTP
and SQL. The agent records public methods only, which matters at stage 6. Nothing was
labelled: the path has no authentication or authorization decision beyond the tenant header
and basic auth that every request carries.

**How the tests reach the code.** Through the real thing: a fresh PostgreSQL 16 container,
the boot jar built from the revision, the suite's own initialization step to seed loan
products, GL accounts and scheduler jobs (`INITIALIZATION_ENABLED=true`, once per empty
database), then the Cucumber runner over HTTPS with the project's default `mifos`
credentials. No mocks anywhere on the path. Recording mode is per request, so each HTTP
request the scenario makes is one recording.

**What was recorded.** The UC6 scenario, eight requests kept as the baseline: create,
approve, disburse 400, re-age, disburse 200, charge-off, GET schedule, payoff. The charge-off
request is 2,884 events with 240 SQL statements.

## Stage 3: apply the change

The same `appmap.yml` and the same suite on HEAD, on the same machine, the same container
image and the same agent. UC6 is still green, and its assertion changed from `-150.0` to `50.0`
in the diff itself. Same eight requests recorded. The charge-off request is 2,924 events with
238 SQL statements.

## Stage 4: review the drift and the coverage

The diff is three files, +58/-4: `AdvancedPaymentScheduleTransactionProcessor` gains a private
helper `keepInstallmentsStartingOnTransactionDate` called from the accelerated-maturity
branch of `processLatestTransaction`. `LoanRepaymentScheduleService` gains a guard
`isPrincipalExceedingRunningBalance` that adds the same-day disbursement to the period data
on the read path. And the feature file changes its expected schedule. Stage 1 of the review
is written up as it stood before the compare in [INTERIM.md](INTERIM.md): the two data
decisions ranked by blast radius, the tests to record, and what the compare must confirm.

Comparing the eight baseline requests against HEAD (`files/compare.py`, and `appmap query
tree` on both indexed recordings): create, approve, both disbursements and the re-age are
byte for byte the same event counts. The charge-off differs at one call and its consequences.
The GET schedule differs only where the schedule rows differ. The payoff closes the loan on
both sides.

Coverage matrix of the diff: the helper's caller, `processLatestTransaction`, is covered by
the charge-off recording, which changed. The helper itself is private and the agent cannot
show it by name. `isPrincipalExceedingRunningBalance` is public but appears in no recording
on HEAD: the guard's condition is not met by this scenario, so the second change is covered
by nothing. That gap stands in the report.

What the baseline already said, before any test was written: the UC6 scenario is green on
both revisions while asserting different numbers, so the project's own test is not a
statement of what the loan should owe. It is a snapshot of what it did owe.

## Stage 5: go deep on that area, on both branches

A review-only feature, `files/ChargeOffProbe.feature` (tag `@AppMapProbe`), repeats the UC6
setup and asserts the intended invariants in the project's own step vocabulary, independent
of the schedule table the pull request rewrites: `Loan status will be "ACTIVE"`, `Loan has
455.54 outstanding amount`, `Loan has 0.0 overpaid amount`, and the head schedule with
installment 3 at balance 50.0. The figure 455.54 comes from the transaction ledger, which is
the same on both revisions. Recorded on both branches under the agent, the same way as
stage 2.

On BASE two scenarios fail at the same step: `Wrong amount in Loan total outstanding. Actual
amount is: 505.54 - But expected amount is: 455.54` (`files/evidence/base-probe-failures.txt`).
On HEAD 38 of 38 steps pass (`files/evidence/head-probe-result.txt`). Run to run the
charge-off recording is stable: four BASE recordings all 2,884 events with overpayment 50.00,
three HEAD recordings all 2,924 events with 0.00. The probe's charge-off request is the gold
trace for this path (`files/manifest.yaml`, `files/traces/{base,head}/06_chargeoff`).

The database after charge-off was read directly (`files/evidence/*-m_loan*.txt`):

    m_loan on BASE   overpaid 50.00   principal repaid 100.00   principal outstanding 500.00   total outstanding 505.54
    m_loan on HEAD   overpaid null    principal repaid 150.00   principal outstanding 450.00   total outstanding 455.54

and `m_loan_transaction` on BASE: disburse 400, down payment 100 to 300, re-age 305.54,
disburse 200 to 500, down payment 50 to 450, accrual 5.54, charge-off 455.54.

## Stage 6: compare and review

The two charge-off trees share the whole chain `executeLoanTransaction → chargeOff →
reprocessTransactions → reprocessProgressiveLoanTransactions → processLatestTransaction` and
diverge at one call, twelve lines apart
(`files/evidence/{base,head}-chargeoff-tree-excerpt.txt`):

    BASE  Loan#getInstallmentsUpToTransactionDate(2026-06-10) → [3 installments]
          LoanScheduleComponent#updateLoanSchedule
            LoanRepaymentScheduleInstallment#copyFrom   ×3
            LoanBalanceService#calculateTotalOverpayment → EUR 50.00

    HEAD  Loan#getInstallmentsUpToTransactionDate(2026-06-10) → [4 installments]
          LoanScheduleComponent#updateLoanSchedule
            LoanRepaymentScheduleInstallment#copyFrom   ×4
            LoanBalanceService#calculateTotalOverpayment → EUR 0.00

SQL on the charge-off request is the same set of statements by table on both sides (11
deletes, 1 insert, 5 updates on `m_loan_repayment_schedule`, 2 inserts and 4 updates on
`m_loan_transaction`, 3 updates on `m_loan`, 6 inserts on `acc_gl_journal_entry`), one fewer
SELECT on the transaction-to-schedule mapping on HEAD. The GL postings for the charge-off are
identical: Loans Receivable 450.00 and Interest Receivable 5.54 credited. So on BASE the GL
wrote off 450.00 of principal while the summary on the same loan carried 500.00 outstanding
and a 50.00 credit owed to the customer that did not exist.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change:
the summary row 50.00 wrong in two directions at once. Intended behaviour confirmed: the
change is confined to `getInstallmentsUpToTransactionDate → updateLoanSchedule`, nothing else
on the request moved. No unintended change. No security decision on the path. One coverage
gap: `isPrincipalExceedingRunningBalance` is reached by no recording, so the review can say
the second change did no harm on this path and not that it is correct.

**Which stage made the bug visible.** Stage 5. The stage 2 baseline recorded the defective
charge-off faithfully on BASE, but with only the project's own green scenario there was
nothing to say the 50.00 overpayment was wrong: the recording shows what ran, not what
should have. The compare at stage 4 pointed at the one call that changed. The probe at
stage 5, asserting the ledger's figure instead of the schedule table, failed on BASE and
passed on HEAD, and that is what turned "changed" into "was wrong, now right". Source
inference gave the hypothesis (a strict date comparison drops the same-day installment), the
trace confirmed it as a return value of 3 against 4 and the overpayment that follows.

**Not an artifact of tracing.** The same probe run with the server started by plain
`java -jar`, no `-javaagent`, no recording written: BASE fails with the same 505.54, HEAD
passes 38 of 38 (`no-agent-control.sh`, log in
`files/evidence/no-agent-control-2026-09-21.log`).

## What the environment could not show

One product configuration
(`LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY`).
Charge-off without accelerated maturity, without auto down payment, and with the second
tranche on a later day were not recorded, and the pull request does not claim to change them.
PostgreSQL only, not MariaDB. The scheduler jobs, the accounting close and the reporting
layer that read the summary row were not exercised, so how far the wrong figure travelled
before the fix is not measured here.

## Tool limitations met

- The Java agent records public methods only. The fix lives in a private helper, so it never
  appears by name, and its effect is the list size 3 to 4 and the fourth `copyFrom`. The public
  frame above it is the trace anchor.
- The recorded return value of `getInstallmentsUpToTransactionDate` on HEAD already shows
  four entries although the source returns three and the helper appends the fourth
  afterwards. The agent renders mutable collections when the event is flushed, not at the
  return instant. Recorded collection sizes are "as of flush".
- `bin/foresight-pr.mjs` and the gold-traces engine's `check --record` assume the record
  command runs the application in-process. Fineract records on a separately started server
  driven by an end-to-end suite, so the stages were run by hand and stability was judged from
  repeated recordings. The runbook needs a server-side recording mode.
- The end-to-end runner needs `INITIALIZATION_ENABLED=true` once per empty database or it
  fails on "Loan product not found" before reaching the loan, and a stopped container from an
  earlier run passes a `docker inspect` existence check. Both were hidden on the machine the
  case was developed on and surfaced only on the clean rerun. `reproduce.sh` now runs
  `bin/preflight.sh` first and recreates the container and databases every run.
- `appmap query tree` needs `appmap index --appmap-dir` on the recording directory first, and
  dotted Java class names return no rows, the slash form does.
- `appmap open` can render blank, so `appmap query ui` is the interface used.

## What is in this folder

    REVIEW.md                 the AppMap behavioral review, findings first
    INTERIM.md                the stage 1 write-up as it stood before the compare
    WALKTHROUGH.md            ten steps for a clean machine, each with the output from the 2026-09-21 rerun
    reproduce.sh              the same unattended: preflight, fresh database, both revisions built, started
                              under the agent, probed, recordings copied out, the two tree excerpts printed
    no-agent-control.sh       the probe on both revisions with no agent attached
    files/appmap.yml          the recorder configuration
    files/ChargeOffProbe.feature   the stage 5 feature
    files/manifest.yaml       gold-trace entry for the charge-off request
    files/compare.py          return values and SQL by table for one request on both sides
    files/traces/{base,head}/ sanitized recordings of the charge-off and payoff requests
    files/evidence/           m_loan and m_loan_transaction rows, probe output, tree excerpts,
                              the clean-clone log and the no-agent log, both dated 2026-09-21
    bin/preflight.sh          dependency check run first by reproduce.sh

Nothing here is sent to the upstream project. The feature file and configuration are added
on top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 20 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-negative-balance-charge-off
    ./reproduce.sh

The script runs `bin/preflight.sh` first (JDK 25, AppMap CLI that can index, agent jar,
Docker answering, image present, hosts reachable) and stops naming the missing dependency
before any test runs. Expected: BASE `Actual amount is: 505.54 - But expected amount is:
455.54`, tree with three `copyFrom` and `calculateTotalOverpayment → EUR 50.00`. HEAD 38 of
38 steps, four `copyFrom`, `→ EUR 0.00`. Then `./no-agent-control.sh` for the same result with
no agent. [WALKTHROUGH.md](WALKTHROUGH.md) is the same run step by step with the expected
line after each step, and `files/evidence/reproduce-clean-2026-09-21.log` is the log of the
run on a clone that did not exist before it.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
