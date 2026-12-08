# Fineract: a written-off loan left 990.39 of its discount fee sitting in a liability account

<!-- cover:start -->
## At a glance

In Apache Fineract a working-capital loan's discount fee sits in a deferred-revenue liability until it is earned. On BASE, writing the loan off left the unearned part of the fee (990.39 in the recording) in that liability for a loan that was closed, booked the gross principal as loss instead of the net, and the summary still reported unrealized income. PR 6428 settles the fee at write-off. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `1bb89089e`): the write-off posts its journal entries and stops; the deferred discount fee is not touched.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `3597c668f`): the write-off runs the final discount-fee amortization, which books the remaining fee and its journal entries.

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
    BASE           1bb89089e   main before the fix, first parent of the merge (committed 2026-09-11 14:09 UTC)
    HEAD           3597c668f   main after the fix, the merge commit of pull request 6428 (2026-09-11 14:16 UTC)
    fix            e13d89330   the pull request's single commit (authored 2026-09-10 16:07 UTC)
    issue          FINERACT-2455 "Write-off does not release the remaining deferred discount fee"
    bug documented 10 Sep 2026, in the pull request title
    bug fixed      11 Sep 2026, pull request 6428
    kind           incorrect persisted accounting: after a write-off the general ledger keeps a
                   credit balance on Deferred Interest Revenue for a closed loan and books the
                   gross principal as loss instead of the net, and the loan summary reports
                   unrealized income on a closed loan
    queue          evlawler/appmap-rules, fineract row 6428; evlawler/goldtrace-examples#21

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one
section per stage of the [protocol](../../PROTOCOL.md). The change under review is a fix, so the
defect is present on BASE and gone on HEAD. It is the second Fineract case and reuses the rig
of [fineract-negative-balance-charge-off](../fineract-negative-balance-charge-off/): same
container, same agent, same `appmap.yml`, same server-side recording.

## What the application does

A working-capital loan (`m_wc_loan`) is disbursed with a discount fee, here 1,000.00 on a
9,000.00 disbursement for a 10,000.00 principal. Under the "accrual with deferred revenue
amortization" accounting rule the fee is not income on day one: it is credited to a liability,
Deferred Interest Revenue (240005), and the close-of-business job releases a slice of it to
Interest Income (404000) every day as a `DISCOUNT_FEE_AMORTIZATION` transaction. The loan
balance row (`m_wc_loan_balance`) tracks `realized_income_from_discount_fee`; the API reports
it as `realizedIncome` and the remainder as `unrealizedIncome`. Three records describe the
loan and are supposed to agree: the transaction ledger (`m_wc_loan_transaction`), the general
ledger (`acc_gl_journal_entry`, entity type 6) and the balance row.

A write-off closes the loan, books the outstanding principal to an expense account (here e4
"Written off") and can be undone. A charge-off is the same idea without closing the loan.

## Stage 0: prerequisites, before AppMap

- Build: `./gradlew :fineract-provider:bootJar -x test ...` on both worktrees, green.
- The project's own tests: the module tests are JUnit with mocked repositories. The end-to-end
  suite is Cucumber against a running server and PostgreSQL. Its write-off scenario
  `WorkingCapitalLoanWriteOff.feature` UC6 (26 steps, the project's own, no discount-fee
  assertion after write-off) is green on BASE.
- App starts and answers a real request: `Started ServerApplication in 47 sec`, then
  `GET /fineract-provider/api/v1/offices` with `mifos:password` and the tenant header, 200,
  against the `fineract_default` database in the `postgres:16-alpine` container.
- The recorded tests reach the code without mocks: the Cucumber runner speaks HTTPS to the
  boot jar, the boot jar speaks JDBC to PostgreSQL.

All four held, so AppMap was set up. Two environment facts that would have read as findings
otherwise: the runner needs `INITIALIZATION_ENABLED=true` once per empty database and an
explicit `false` afterwards (unset fails with a `ConversionFailedException` on a null
boolean), and `pkill -f <jar>` in a shell chain matches the chain's own shell.

## Stage 1: where the bug is

The pull request title says it: write-off does not release the remaining deferred discount fee.
Before it, `WorkingCapitalLoanWriteOffWriteServiceImpl#writeOff` posted the principal loss and
stopped, while `chargeOff` already called
`processFinalDiscountFeeAmortizationOnChargeOff`. The fix generalizes that method to
`processFinalDiscountFeeAmortization`, calls it from write-off and undo write-off, and teaches
the accounting processor to credit the write-off expense account (or the mapped write-off
reason account) instead of the charge-off one when the loan is closed written off.

This knowledge chose BASE and HEAD and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** The server runs as its own process, so the AppMap Java agent was
attached to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The
`appmap.yml` (`files/appmap.yml`) records the working-capital-loan services, API and domain
(shallow), the journal-entry services, and the loan-account subsystem kept from the first
Fineract case, with the agent's built-in HTTP and SQL hooks. Recording mode is per request.

**What was recorded.** The probe feature (below) drives three scenarios; every HTTP request
the runner makes is one recording, 348 on BASE. The first recording inspected contained the
application functions of the write-off path (`writeOff`, `postJournalEntries`,
`persistJournalEntry`), not only framework calls.

## Stage 3: apply the change

Same `appmap.yml`, same probe feature, same container image and agent on HEAD. 388 and 382
recordings on the two runs (the extra requests are the assertions UC24 can only reach on HEAD).

## Stage 4: review the drift and the coverage

The diff is +376/-53 over 8 files, 322 of them the new Cucumber scenarios UC24 to UC29.
Changed public symbols reached by the recordings, counted over the recording directory on
both sides: `writeOff` 3/3, `undoWriteOff` 2/3, `chargeOff` 1/1, `undoChargeOff` 1/1,
`processFinalDiscountFeeAmortizationOnChargeOff` 1 on BASE against
`processFinalDiscountFeeAmortization` 4 on HEAD, `undoDiscountFeeAmortizationOnChargeOff` 1
against `undoFinalDiscountFeeAmortization` 4, `postJournalEntriesForDiscountFeeAmortization`
6 against 9. Not reached on either side: `WorkingCapitalLoanTransactionReprocessingServiceImpl`
(a renamed call inside a reprocess the probe never triggers). That gap stands in the report.

The write-off request differs between the sides at exactly one call (`files/tree.py` on the
two recordings): after `postJournalEntries`, HEAD calls
`processFinalDiscountFeeAmortization`. Everything above it is the same shape.

## Stage 5: go deep on that area, on both branches

`files/WriteOffDiscountFeeProbe.feature` has three scenarios in the project's step vocabulary:
a state-only scenario (write-off, COB a month later, undo, payoff, no accounting assertions,
so it completes on both sides), UC24 copied from the PR's own feature (write-off releases the
fee, undo restores it, with the journal rows asserted), and UC27 as a control (write-off after
charge-off must not amortize twice). Recorded on both branches, twice each.

BASE: `3 scenarios (2 passed, 1 failed)`, UC24 stops at `Working Capital Loan has
transactions: expected: <6> but was: <5>`, the missing row being the 990.39 amortization
(`files/evidence/base-probe-failure.txt`). HEAD: 3 of 3, 82 of 82 steps, both runs
(`head-probe-result.txt`).

The database after the write-off was read directly (`files/evidence/*-ledger-*.txt`). The
UC24 loan on BASE is left closed written off with `realized_income_from_discount_fee 9.61`,
Deferred Interest Revenue Cr 990.39, Written off Dr 9,950.00. On HEAD the same point has
realized income 1,000.00, Deferred Interest Revenue 0.00, Written off Dr 8,959.61, and after
the undo and payoff the loan ends with Interest Income Cr 1,000.00 and Written off 0.00.

## Stage 6: compare and review

The two write-off trees (`files/evidence/{base,head}-uc24-writeoff-tree.txt`) share
`executeLoanTransactionById → writeOff → WriteOffDomainService#writeOff → INSERT
m_wc_loan_transaction → postJournalEntries (2 × INSERT acc_gl_journal_entry)` and diverge
after it:

    BASE  (end of request)                                   246 events, 76 SQL, 2 journal rows

    HEAD  WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#processFinalDiscountFeeAmortization
            INSERT m_wc_loan_transaction  (DISCOUNT_FEE_AMORTIZATION 990.39)
            INSERT m_wc_loan_transaction_relation
            #postJournalEntriesForDiscountFeeAmortization
              INSERT acc_gl_journal_entry  Dr 240005 Deferred Interest Revenue 990.39
              INSERT acc_gl_journal_entry  Cr e4 Written off 990.39
            #recalculateRealizedIncome
          UPDATE m_wc_loan_balance (realized_income_from_discount_fee)
                                                             312 events, 91 SQL, 4 journal rows

Undo: HEAD runs `undoFinalDiscountFeeAmortization` first and reverses the linked amortization
and its two rows before reversing the write-off (314 events); BASE reverses the write-off only
(242). Charge-off and undo charge-off are the same on both sides, including the GL rows
(`*-uc27-ledger-final.txt`), and the write-off after a charge-off adds no second amortization
on either side.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change.
Intended behaviour confirmed. No unintended change. No security decision on the path. One
coverage gap named.

**Which stage made the bug visible.** Stage 5, as in the first Fineract case. The BASE
baseline recorded the write-off faithfully, and nothing in it says a row is missing. The
coverage count at stage 4 pointed at the two new symbols. The probe, asserting the intended
ledger in the project's own words, failed on BASE at the transaction count and passed on
HEAD, and the tree then showed the one call that supplies the sixth row. The direct ledger
read turned "one transaction short" into "990.39 left in a liability account for a closed
loan".

**Not an artifact of tracing.** The same probe with the server started by plain `java -jar`,
no agent, no recording written: HEAD 3 of 3, 82 of 82
(`files/evidence/no-agent-control-head-2026-09-22.log`). The BASE failure is an assertion on
the API response, not on a trace.

## What the environment could not show

One product (`WCLP_ADVANCED_ACCOUNTING`), one fee, PostgreSQL only. The PR's other scenarios
(mapped write-off reason, NONE accounting, backdated write-off, business events) were not
recorded. Reprocessing of a charged-off loan was not triggered. How many loans in a real
portfolio carried the 990.39-shaped balance before the fix is not measured here.

## Tool limitations met

- Server-side recording again: the gold-traces engine's `check --record` cannot drive a
  separately started server, so record, index, compare and coverage were run by hand.
- Request recordings do not carry the query string, so `?command=writeoff` is not in the
  recording; the request is identified by the service method it reaches (`files/tree.py`).
- The Java agent records public methods only. The account routing that changed is in private
  helpers; its effect is the account on the credit row.
- A scenario that fails mid-way leaves the loan in its failed state, which is useful (that is
  the BASE ledger evidence) but means the BASE side has no UC24 undo recording. The state-only
  scenario supplies the BASE undo.

## What is in this folder

    REVIEW.md                   the AppMap behavioral review, findings first
    reproduce.sh                unattended: preflight, fresh database, both revisions built, started under
                                the agent, real request, probe, ledger rows and write-off tree per side
                                (AGENT=0 for the no-agent control)
    bin/preflight.sh            dependency check run first by reproduce.sh
    files/appmap.yml            the recorder configuration
    files/WriteOffDiscountFeeProbe.feature   the stage 5 feature
    files/manifest.yaml         gold-trace entries for the write-off, undo and charge-off requests
    files/tree.py               prints the application calls and writing SQL of one request
    files/traces/{base,head}/   sanitized recordings: write-off and undo (state and UC24), charge-off,
                                write-off, undo write-off, undo charge-off (UC27)
    files/evidence/             ledger rows, probe output, tree excerpts, the no-agent log, dated 2026-09-22

Nothing here is sent to the upstream project. The feature file and configuration are added on
top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 20 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-write-off-keeps-deferred-discount-fee
    ./reproduce.sh

Expected: BASE `expected: <6> but was: <5>`, ledger with Deferred Interest Revenue -990.39 and
Written off 9950.00, tree ending at `postJournalEntries`. HEAD 3 scenarios passed, tree
continuing into `processFinalDiscountFeeAmortization`. Then `AGENT=0 ./reproduce.sh` for the
same pass/fail with no agent.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
