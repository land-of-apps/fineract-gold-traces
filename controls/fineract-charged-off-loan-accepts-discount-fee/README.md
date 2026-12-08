# Fineract: a charged-off loan took a new discount fee, grew its receivable and could not be un-charged-off

<!-- cover:start -->
## At a glance

Apache Fineract is a core banking platform. A charged-off working-capital loan has already been written to expense in full. On BASE, such a loan still accepted a new discount fee: its receivable and a deferred-revenue liability grew on a loan the bank had already written off, and the charge-off could no longer be undone. PR 6431 (FINERACT-2455) refuses the fee. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

![What goes wrong](diagrams/issue-flow.svg)

## What the recordings show

Every call, query and exception below is from the AppMap recordings committed in this folder. The boxes quote the source line behind each step. Drawn with the `appmap-diagram` skill from getappmap/skills; the notes behind them are in [`diagrams/`](diagrams/), so they can be drawn again.

**Before** (BASE `4b95e9d5f`): the discount fee on the charged-off loan is accepted: the loan row is updated and two journal entries are written.

![sequence-base](diagrams/sequence-base.png)

**After** (HEAD `1bb89089e`): `makeDiscountFee` refuses the fee with `GeneralPlatformDomainRuleException`; nothing is posted and the command is recorded as failed.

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
    BASE           4b95e9d5f   main before the fix, first parent of the merge (committed 2026-09-11 14:03 UTC)
    HEAD           1bb89089e   main after the fix, the merge commit of pull request 6431 (2026-09-11 14:09 UTC)
    fix            061c224b8   the production commit (authored 2026-09-10 16:58 UTC), b3ffffb72 its e2e scenarios
    issue          FINERACT-2455 "WC - Reject discount fee on a charged-off loan"
    bug documented 10 Sep 2026, in the pull request title
    bug fixed      11 Sep 2026, pull request 6431
    kind           missing state check on a write: a charged-off working-capital loan accepts a
                   discount fee, so its receivable and a deferred-revenue liability grow on a loan
                   already expensed in full, and the charge-off can no longer be undone
    queue          evlawler/appmap-rules, fineract row 6431

The review of HEAD against BASE is in [REVIEW.md](REVIEW.md), written as the review the pull
request would have received before merge. This README records how it was produced, one
section per stage of the [protocol](../../PROTOCOL.md). The change under review is a fix, so the
defect is present on BASE and gone on HEAD. It is the third Fineract case and reuses the rig
of [fineract-write-off-keeps-deferred-discount-fee](../fineract-write-off-keeps-deferred-discount-fee/):
same container, same agent, same `appmap.yml`, same server-side recording. HEAD here is the
BASE of that case.

## What the application does

A working-capital loan (`m_wc_loan`) is disbursed, here 9,000.00, and may carry a discount fee
posted against a disbursement. Under the "accrual with deferred revenue amortization" rule the
fee is added to the receivable (Dr 112601 Loans Receivable) and credited to a liability
(240005 Deferred Interest Revenue) that the close-of-business job releases to income day by
day. A charge-off writes the whole outstanding principal to expense (744007 Credit Loss/Bad
Debt), flags the loan `is_charged_off`, and can be undone as long as no user transaction was
posted after it. Three records describe the loan and are supposed to agree: the transaction
ledger (`m_wc_loan_transaction`), the general ledger (`acc_gl_journal_entry`, entity type 6)
and the balance row (`m_wc_loan_balance`).

## Stage 0: prerequisites, before AppMap

- Build: `./gradlew :fineract-provider:bootJar -x test ...` on both worktrees, green.
- The project's own tests: module tests are JUnit with mocked repositories. The end-to-end
  suite is Cucumber against a running server and PostgreSQL. Its write-off scenario
  `WorkingCapitalLoanWriteOff.feature` UC6 (26 steps, the project's own) was run green on
  `1bb89089e`, this case's HEAD, for the previous case; the project's charge-off feature
  before this PR has no post-charge-off fee step.
- App starts and answers a real request: `Started ServerApplication`, then
  `GET /fineract-provider/api/v1/offices` with `mifos:password` and the tenant header, 200,
  against the `fineract_default` database in the `postgres:16-alpine` container, on all three
  runs (`real request: GET /offices 200`).
- The recorded tests reach the code without mocks: the Cucumber runner speaks HTTPS to the
  boot jar, the boot jar speaks JDBC to PostgreSQL.

All four held, so AppMap was set up. Environment facts that would have read as findings
otherwise: a database cannot be dropped while a previous server still holds connections
(`database "fineract_default" is being accessed by other users`), and the runner needs
`INITIALIZATION_ENABLED=true` on an empty database.

## Stage 1: where the bug is

The pull request title says it: reject discount fee on a charged-off loan. Before it,
`WorkingCapitalLoanWritePlatformServiceImpl#makeDiscountFee` validated the amount, the note
and that the loan was open, and a charged-off loan is still open (`ACTIVE`, status 300). The
fix is five lines: `if (loan.isChargedOff()) throw new GeneralPlatformDomainRuleException(
"error.msg.wc.loan.is.charged.off", ...)` ahead of the validator. The rest of the diff is two
step definitions and two Cucumber scenarios (REST and batch API).

This knowledge chose BASE and HEAD and was used again only at stage 6 to judge the result.

## Stage 2: the baseline on BASE

**Recording depth.** The server runs as its own process, so the AppMap Java agent was
attached to the `fineract-provider` boot jar with `-javaagent` and the suite drove it. The
`appmap.yml` (`files/appmap.yml`) records the working-capital-loan services, API and domain
(shallow), the journal-entry services and the loan-account subsystem, with the agent's
built-in HTTP and SQL hooks. Recording mode is per request.

**What was recorded.** The probe feature (below) drives two scenarios; every HTTP request the
runner makes is one recording, 837 on BASE. The first recording inspected contained the
application functions of the fee path (`makeDiscountFee`, `discountFee`,
`postJournalEntriesForDiscountFee`), not only framework calls.

## Stage 3: apply the change

Same `appmap.yml`, same probe feature, same container image and agent on HEAD. 859
recordings (the extra requests are the undo and its assertions that scenario 1 reaches only
on HEAD).

## Stage 4: review the drift and the coverage

The diff is +123/-1 over 7 files, 5 lines of production code. The one changed symbol,
`makeDiscountFee`, is reached by two recordings per side. `isChargedOff` is a domain getter
in a shallow package and does not appear as a call. The fee request differs between the sides
at exactly one point (`files/tree.py` on the two recordings): after `makeDiscountFee`, BASE
goes on to `WorkingCapitalLoanTransaction#discountFee` and 79 SQL statements, HEAD ends with
the exception and 35.

## Stage 5: go deep on that area, on both branches

`files/ChargedOffDiscountFeeProbe.feature` has two scenarios in the project's step vocabulary.
Scenario 1 is the contract the PR asserts: disburse, charge off, post a 1,000.00 fee and
expect 403 `error.msg.wc.loan.is.charged.off`, then undo the charge-off and check the loan is
`Active` with `chargedOff false`. Scenario 2 is state only: the same loan, the fee posted
without an assertion, COB the next day, then undo the charge-off. It exists so that BASE, where
the fee goes through, shows what the loan is left with.

BASE: `2 scenarios (2 failed)`. Scenario 1 at the fee step, `Expected call to fail, but it
succeeded`. Scenario 2 at the undo, 403 `charge-off cannot be undone. User transaction was
found after charge-off!` (`files/evidence/base-probe.log`). HEAD: `2 scenarios (1 passed,
1 failed)`, scenario 1 through to the undo and the `Active` check, scenario 2 stopped at the
fee by the new 403 (`head-probe.log`).

The database after the fee was read directly (`files/evidence/base-loan*-ledger-*.txt`,
`head-loans-ledger-*.txt`). The BASE loan is left charged off with `discount 1000.00`,
balance `principal 10000.00` on a 9,000.00 disbursement, a rewritten amortization model and
maturity, Loans Receivable Dr 1,000.00 and Deferred Interest Revenue Cr 1,000.00 on top of the
charge-off's Credit Loss Dr 9,000.00. The HEAD loan has the charge-off rows only, and after
the undo nets to zero.

## Stage 6: compare and review

The two fee trees (`files/evidence/{base,head}-loan1-makeDiscountFee-tree.txt`) share
`executeLoanTransactionById → INSERT m_portfolio_command_source → makeDiscountFee` and
diverge there:

    HEAD  GeneralPlatformDomainRuleException, UPDATE m_portfolio_command_source (failed)
                                                             86 events, 35 SQL, 0 loan writes, 403

    BASE  WorkingCapitalLoanTransaction#discountFee
            UPDATE m_wc_loan (discount)
            INSERT m_wc_loan_transaction  (DISCOUNT_FEE 1000.00)
            INSERT m_wc_loan_transaction_relation, INSERT m_wc_loan_transaction_allocation
          WorkingCapitalLoanAmortizationScheduleWriteServiceImpl#applyDiscountFeeAdjustment
            UPDATE m_wc_loan (expected_maturedon_date), UPDATE m_wc_loan_amortization_model
          AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan#postJournalEntriesForDiscountFee
            INSERT acc_gl_journal_entry  Dr 112601 Loans Receivable 1000
            INSERT acc_gl_journal_entry  Cr 240005 Deferred Interest Revenue 1000
          UPDATE m_wc_loan_balance (total_discount_fee, principal)
                                                             248 events, 79 SQL, 2 journal rows, 200

Undo: on BASE `undoChargeOff` stops after `getLastUserTransaction` with the 403 (110
events); on HEAD it runs through `liftChargeOff` and `postReversalJournalEntries`, four
journal rows, 200 (174 events). The charge-off itself is the same on both sides, same two
journal rows.

The review is [REVIEW.md](REVIEW.md). One finding, latent on BASE and fixed by the change.
Intended behaviour confirmed. No unintended change. No security decision on the path.

**Which stage made the bug visible.** Stage 5, as in the two earlier Fineract cases. The BASE
baseline recorded the fee faithfully and nothing in it says the loan should have refused. The
probe, asserting the intended refusal in the project's own words, failed on BASE and passed on
HEAD, and the state-only scenario turned "the fee went through" into "the receivable and a
liability grew on an expensed loan, and the charge-off is now locked in".

**Not an artifact of tracing.** The same probe with the server started by plain `java -jar`,
no agent, no recording written: BASE `2 scenarios (2 failed)`, the same two messages
(`files/evidence/base-noagent-probe.log`). The BASE failures are assertions on the API
response, not on a trace.

## What the environment could not show

One product (`WCLP_ACC_DEF_REV_AM`), one fee, same-day charge-off, PostgreSQL only. The PR's
batch-API scenario was not recorded. The fee on a loan that is not charged off, and the fee
adjustment, were not recorded on either side. How many charged-off loans in a real portfolio
carry a post-charge-off fee is not measured here.

## Tool limitations met

- Server-side recording again: the gold-traces engine's `check --record` cannot drive a
  separately started server, so record, tree and coverage were run by hand.
- Request recordings do not carry the query string, so `?command=discountFee` is not in the
  recording; the request is identified by the service method it reaches (`files/tree.py`).
- The Java agent records public methods only, and the validator sits outside the recorded
  packages, so what BASE checked before writing is inferred from the writes that follow.
- The two scenarios cannot both complete on both sides: the fix changes the outcome of the
  fee step, so BASE's undo recording comes from scenario 2 and HEAD's from scenario 1.

## What is in this folder

    REVIEW.md                   the AppMap behavioral review, findings first
    reproduce.sh                unattended: preflight, fresh database, both revisions built, started under
                                the agent, real request, probe, ledger rows and request trees per side
                                (AGENT=0 for the no-agent control)
    bin/preflight.sh            dependency check run first by reproduce.sh
    files/appmap.yml            the recorder configuration
    files/ChargedOffDiscountFeeProbe.feature   the stage 5 feature
    files/manifest.yaml         gold-trace entries for the fee, charge-off and undo requests
    files/tree.py               prints the application calls and writing SQL of one request
    files/traces/{base,head}/   sanitized recordings (authorization header redacted): charge-off,
                                discount fee and undo charge-off for the two loans
    files/evidence/             ledger rows, probe output on both sides, tree excerpts, the no-agent log,
                                dated 2026-09-22

Nothing here is sent to the upstream project. The feature file and configuration are added on
top of two of its existing commits in a local clone.

## Reproduce the review

Needs Linux x86_64 with Docker, git, curl, python3, about 12 GB free, and network to
github.com, Maven Central and Docker Hub. About 20 minutes, most of it two boot-jar builds.

    git clone https://github.com/evlawler/goldtrace-examples
    cd goldtrace-examples/fineract-charged-off-loan-accepts-discount-fee
    ./reproduce.sh

Expected: BASE `2 scenarios (2 failed)`, `Expected call to fail, but it succeeded` and
`charge-off cannot be undone`, ledger with Deferred Interest Revenue -1000.00 and balance
principal 10000.00, fee tree running into `postJournalEntriesForDiscountFee`. HEAD
`2 scenarios (1 passed, 1 failed)`, the failure being scenario 2's fee step at 403, fee tree
ending at `makeDiscountFee`. Then `AGENT=0 ./reproduce.sh` for the same pass/fail with no agent.

Repositories, commits and pull request numbers are named. The people who wrote them are not.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
