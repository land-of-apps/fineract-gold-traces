# Apache Fineract PR #6428, reviewed from its runtime behavior

**Verdict: the PR fixes a latent accounting defect that was live on base, does what it says,
and the recordings show nothing else on the write-off, undo and charge-off paths changed.**
⚫→✅ on the one finding, no 🔴. One coverage gap named below.

| | |
| --- | --- |
| Upstream | [apache/fineract#6428](https://github.com/apache/fineract/pull/6428), FINERACT-2455 "Write-off does not release the remaining deferred discount fee". Feature commit `e13d893` authored 2026-09-10 16:07 UTC, merged 2026-09-11 14:16 UTC |
| Base (2026-09-11 14:09 UTC) | `1bb89089ebf8a00544d63f2fd23c3bff7cfe93c1`, main before the PR (first parent of the merge) |
| Head (2026-09-11 14:16 UTC) | `3597c668fad621ac4783725e96396153c7d6e9c0`, main after the PR, the merge commit |
| Recorded on | 2026-09-22, both revisions on the same machine, same PostgreSQL 16 container, same agent, two runs per side |
| Diff | 8 files, +376/-53: `WorkingCapitalLoanWriteOffWriteServiceImpl`, `WorkingCapitalLoanDiscountFeeAmortizationService[Impl]`, `WorkingCapitalLoanChargeOffWriteServiceImpl`, `WorkingCapitalLoanTransactionReprocessingServiceImpl`, `AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan`, one unit test, one Cucumber feature (+322 lines, UC24 to UC29) |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS. No mocks anywhere on the path |

## The finding in one paragraph

A working-capital loan carries a 1,000.00 discount fee that is booked as deferred revenue
(liability 240005 "Deferred Interest Revenue") and released to income day by day by the
close-of-business job. After one day 9.61 has been released and 990.39 is still deferred. The
loan is then written off. On base the write-off posts the principal loss (9,950.00 to expense
"Written off") and stops: the loan is `CLOSED_WRITTEN_OFF`, its summary still says
`unrealizedIncome 990.39`, and the general ledger keeps a **990.39 credit balance on Deferred
Interest Revenue for a loan that no longer exists**, with the write-off expense overstated by
the same amount. Nothing later touches it: the next COB run on the closed loan posts nothing.
Head posts a final `DISCOUNT_FEE_AMORTIZATION` of 990.39 inside the write-off (debit the
liability, credit the write-off expense), so the deferred balance is 0.00 and the expense is
the net loss 8,959.61. Undo of the write-off on head reverses that entry together with the
write-off. On base there is nothing to reverse.

## Base 2026-09-11 14:09 UTC ⚫ defect present, head 2026-09-11 14:16 UTC ✅ fixed

### What the trace shows (POST /working-capital-loans/{id}/transactions?command=writeoff)

Same chain on both sides down to the journal posting
(`files/evidence/{base,head}-uc24-writeoff-tree.txt`):

```
WorkingCapitalLoanTransactionsApiResource#executeLoanTransactionById
  WorkingCapitalLoanWriteOffWriteServiceImpl#writeOff
    WorkingCapitalLoanWriteOffDomainService#writeOff
    UPDATE m_wc_loan (loan_status_id, written_off_on_date, closedon_date)
    UPDATE m_wc_loan_balance (principal_written_off)
    INSERT m_wc_loan_transaction                       (the write-off, 9950.00)
    AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan#postJournalEntries
      INSERT acc_gl_journal_entry  x2                  (Dr e4 Written off 9950 / Cr 112601 Loans Receivable 9950)
```

Base stops there: 246 events, 76 SQL statements, 2 journal rows. Head continues:

```
    WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#processFinalDiscountFeeAmortization
      WorkingCapitalLoanTransaction#discountFeeAmortization
      INSERT m_wc_loan_transaction                     (DISCOUNT_FEE_AMORTIZATION 990.39)
      INSERT m_wc_loan_transaction_relation            (linked to the write-off)
      AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan#postJournalEntriesForDiscountFeeAmortization
        INSERT acc_gl_journal_entry  x2                (Dr 240005 Deferred Interest Revenue 990.39 / Cr e4 Written off 990.39)
      WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#recalculateRealizedIncome
  UPDATE m_wc_loan_balance (realized_income_from_discount_fee)
```

312 events, 91 SQL statements, 4 journal rows. The credit account of the final amortization
is the write-off expense, not income: the fee was never earned, it offsets the loss.

Undo (`command=undo-writeoff`, `files/evidence/head-uc24-undo-writeoff-tree.txt` and
`base-state-undo-writeoff-tree.txt`): head calls `undoFinalDiscountFeeAmortization` first,
finds the linked amortization through `m_wc_loan_transaction_relation`, marks it reversed,
posts the two reversal rows, then reverses the write-off itself. Base reverses the write-off
only (242 vs 314 events).

### What the database shows after write-off (`files/evidence/*-ledger-*.txt`)

`m_wc_loan_balance` and the general ledger, summed per account for the loan, UC24 loan on base
(loan 21, `base-uc24-ledger-after-writeoff.txt`):

| | status | realized income | principal written off | 240005 Deferred Interest Revenue | e4 Written off | 404000 Interest Income |
| --- | --- | --- | --- | --- | --- | --- |
| base | 601 closed written off | **9.61** of 1000.00 | 9950.00 | **Cr 990.39** | **Dr 9950.00** | Cr 9.61 |
| head | 601 closed written off | 1000.00 | 9950.00 | 0.00 | Dr 8959.61 | Cr 9.61 |

(The head row is the state between the write-off and the undo in the same run; after the undo
and the closing repayment the head loan ends with Deferred Interest Revenue 0.00, Interest
Income Cr 1000.00 and Written off 0.00, `head-uc24-ledger-after-undo-and-payoff.txt`.)

`m_wc_loan_transaction` on base after write-off: disbursement 9000, discount fee 1000,
repayment 50, amortization 9.61, write-off 9950. Five rows. Head has six, the sixth the
990.39 amortization dated the write-off day and linked to it.

### How it surfaces

The intended behaviour, written in the project's own Cucumber vocabulary and identical to
the scenario the PR adds (`files/WriteOffDiscountFeeProbe.feature`, UC24), run against base:

```
✘ And Working Capital Loan has transactions:
      org.opentest4j.AssertionFailedError: expected: <6> but was: <5>
3 scenarios (2 passed, 1 failed)
```

Against head: 3 scenarios, 82 steps, all pass, on two runs and once more with no agent
attached (`files/evidence/head-probe-result.txt`, `no-agent-control-head-2026-09-22.log`).

Consequence on base: every written-off working-capital loan that still had deferred discount
fee leaves that fee as a permanent liability balance, and books the gross principal as loss
instead of the net. Over a portfolio this is a systematic overstatement of both a liability
and an expense by the unamortized fee of every write-off, and the loan summary reports
`unrealizedIncome` on a closed loan. Nothing in the application corrects it afterwards: in
the state-only scenario the COB run a month after the write-off adds no transaction and no
journal row to the closed loan on either side (`base-state-ledger-after-undo-and-payoff.txt`,
rows between the write-off and the undo).

## Intended, confirmed by a recording ✅

- The change is confined to write-off and undo write-off. Outside the two new calls the base
  and head trees are the same shape; the 66 extra events on the write-off request are the
  amortization service, one transaction insert, one relation insert, two journal inserts and
  the realized-income update.
- Charge-off is a control (UC27, `uc27_*` traces): the charge-off already released the fee on
  both sides through the renamed pair `processFinalDiscountFeeAmortizationOnChargeOff` (base)
  / `processFinalDiscountFeeAmortization` (head), and the write-off that follows a charge-off
  adds no second amortization on either side (246 vs 248 events, same two journal rows). Both
  undos restore income on both sides. UC27 passes on base and head.
- The write-off with mapped write-off reason, NONE accounting, backdated write-off and the
  business events (UC25, UC26, UC28, UC29 in the PR) were not recorded here, see limits.
- The renamed methods and the generalized `routeToExpense` account resolution in the
  accounting processor are reached by every charge-off and write-off recording on head; the
  charge-off GL rows are unchanged from base.

## Unintended 🔴

None. No trace moved in code the diff does not touch, the charge-off path posts the same rows,
no pinned behaviour flipped from pass to fail.

## Security

Nothing on the path is an authn/authz decision. Both sides authenticate the same way (`mifos`
basic auth, tenant header); the SQL touches the loan's own rows and its journal entries. Per
Fineract's `SECURITY.md` the in-scope surface is the REST API and its authorization, which this
PR does not alter.

## Coverage and limits

- One product (`WCLP_ADVANCED_ACCOUNTING`, accrual with deferred revenue amortization), one
  discount fee, PostgreSQL only. The mapped write-off reason (UC26), NONE accounting (UC25),
  the backdated write-off (UC28) and the business events (UC29) are asserted by the PR's own
  feature and were not recorded here, so the review says the fix is right on this path, not on
  all four.
- `WorkingCapitalLoanTransactionReprocessingServiceImpl`, whose call was renamed by the diff,
  appears in no recording on either side: nothing in the probe triggers a reprocess of a
  charged-off loan. The rename is mechanical, but the recordings cannot say that.
- The Java agent records public methods only. `resolveAmortizationCreditAccount` and
  `writeOffExpenseAccount` are private; their effect is visible as the account on the credit
  journal row (e4 "Written off") of the final amortization.
- Run-to-run stability: the UC24 write-off request is 246 events / 76 SQL on both base runs
  and 312 / 91 on both head runs; the undo is 242 / 82 and 314 / 98. The probe stands as the
  gold trace for this path (`files/manifest.yaml`).
- The gold-traces engine's `check --record` was not used: Fineract records on a separately
  started server driven by an E2E suite, so the record, compare and coverage steps were run by
  hand (`files/tree.py`, `appmap index`, per-symbol counts over the recording directory).

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, boot jar on base, start it under the
agent, real request, probe feature, ledger rows and write-off tree for the UC24 loan, repeat
on head. `AGENT=0 ./reproduce.sh` is the no-agent control. Sanitized recordings of the
write-off, undo and charge-off requests for both sides are under `files/traces/`.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
