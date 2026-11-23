# Apache Fineract PR #6431, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. A charged-off working-capital
loan accepted a new discount fee, grew its receivable and its deferred-revenue liability by the
fee, and could then never have its charge-off undone. Head refuses the fee before any write.
Nothing else on the charge-off and undo paths changed.** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [apache/fineract#6431](https://github.com/apache/fineract/pull/6431), FINERACT-2455 "WC - Reject discount fee on a charged-off loan". Fix commit `061c224` authored 2026-09-10 16:58 UTC, e2e commit `b3ffffb` 2026-09-11 11:44 UTC, merged 2026-09-11 14:09 UTC |
| Base (2026-09-11 14:03 UTC) | `4b95e9d5f576971e3e74fa20ab60edcf3ec01755`, main before the PR (first parent of the merge, itself the merge of #6417) |
| Head (2026-09-11 14:09 UTC) | `1bb89089ebf8a00544d63f2fd23c3bff7cfe93c1`, main after the PR, the merge commit |
| Recorded on | 2026-09-22, both revisions on the same machine, same PostgreSQL 16 container, same agent, plus one base run with no agent |
| Diff | 7 files, +123/-1. Production: 5 lines in `WorkingCapitalLoanWritePlatformServiceImpl#makeDiscountFee` (`if (loan.isChargedOff()) throw new GeneralPlatformDomainRuleException("error.msg.wc.loan.is.charged.off", ...)`). The rest: two step definitions, two Cucumber scenarios (+88 lines), two documentation lines |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS. No mocks anywhere on the path |

## The finding in one paragraph

A working-capital loan is disbursed (9,000.00 paid out on a 9,000.00 principal) and charged
off the same day: the charge-off books the whole principal to expense (Dr 744007 Credit
Loss/Bad Debt 9,000.00 / Cr 112601 Loans Receivable 9,000.00) and flags the loan
`is_charged_off`. Someone then posts a 1,000.00 discount fee against the disbursement. On base
the request is accepted (200): the fee transaction is inserted, `m_wc_loan.discount` becomes
1,000.00, the balance row's `principal` rises from 9,000.00 to **10,000.00 on a loan already
fully expensed**, the amortization schedule is rewritten and the maturity date moved, and the
ledger gets Dr 112601 Loans Receivable 1,000.00 / Cr 240005 Deferred Interest Revenue
1,000.00. The loan now claims 1,000.00 more receivable than was written to loss and carries a
1,000.00 unearned-income liability while charged off. It is also stuck: the next
`undo-charge-off` answers 403 "charge-off cannot be undone. User transaction was found after
charge-off!", because the fee is a user transaction dated after the charge-off. On head the
same request stops in `makeDiscountFee` with 403 `error.msg.wc.loan.is.charged.off` before
any insert, and the undo that follows succeeds and posts its reversal rows.

## Base 2026-09-11 14:03 UTC ⚫ defect present, head 2026-09-11 14:09 UTC ✅ fixed

### What the trace shows (POST /working-capital-loans/{id}/transactions?command=discountFee)

Both sides enter the same way (`files/evidence/{base,head}-loan1-makeDiscountFee-tree.txt`):

```
WorkingCapitalLoanTransactionsApiResource#executeLoanTransactionById
  INSERT m_portfolio_command_source
  WorkingCapitalLoanWritePlatformServiceImpl#makeDiscountFee
```

Head stops there: `GeneralPlatformDomainRuleException`, `UPDATE m_portfolio_command_source`
(the audit row marked failed), 403. 86 events, 35 SQL statements, none of them writes to the
loan. Base continues:

```
    WorkingCapitalLoanTransactionRelationRepository#findByToTransactionAndFromTransactionReversedAndFromTransactionTransactionType
    WorkingCapitalLoanTransaction#discountFee
    UPDATE m_wc_loan (discount)
    INSERT m_wc_loan_transaction                       (DISCOUNT_FEE 1000.00, type 44)
    INSERT m_wc_loan_transaction_relation              (linked to the disbursement)
    WorkingCapitalLoanTransactionAllocation#forDisbursementDiscount
    INSERT m_wc_loan_transaction_allocation
    WorkingCapitalLoanAmortizationScheduleWriteServiceImpl#applyDiscountFeeAdjustment
      ProjectedAmortizationScheduleRepositoryWrapperImpl#readModel / #writeModel
      UPDATE m_wc_loan (expected_maturedon_date)
      UPDATE m_wc_loan_amortization_model
    AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan#postJournalEntriesForDiscountFee
      INSERT acc_gl_journal_entry  x2                  (Dr 112601 Loans Receivable 1000 / Cr 240005 Deferred Interest Revenue 1000)
    UPDATE m_wc_loan_balance (total_discount_fee, principal)
    UPDATE m_wc_loan_delinquency_range_schedule
```

248 events, 79 SQL statements, 2 journal rows, 200. Nothing between `makeDiscountFee` and
`discountFee` refuses the request: a charged-off loan is still `ACTIVE` (status 300), so the
open-loan check passes.

Undo (`command=undo-charge-off`): on base after the fee
(`base-loan2-undoChargeOff-tree.txt`) `WorkingCapitalLoanChargeOffWriteServiceImpl#undoChargeOff`
calls `findChargedOffTransaction`, then `getLastUserTransaction`, finds the fee, and returns
403 (110 events). On head after the refused fee (`head-loan1-undoChargeOff-tree.txt`) the same
method continues into `undoDiscountFeeAmortizationOnChargeOff`, `WorkingCapitalLoan#liftChargeOff`
and `postReversalJournalEntries` with four `persistJournalEntry` calls, 200 (174 events).

### What the database shows after the fee (`files/evidence/base-loan*-ledger-after-fee-on-charged-off.txt`)

Base, loan 2, still charged off (`is_charged_off t`, `charged_off_on_date 2026-01-01`,
`discount 1000.00`, maturity moved to 2026-07-20):

| | principal | total disbursement | total discount fee | 112601 Loans Receivable | 240005 Deferred Interest Revenue | 744007 Credit Loss |
| --- | --- | --- | --- | --- | --- | --- |
| base | **10000.00** | 9000.00 | **1000.00** | Cr 8000.00 net | **Cr 1000.00** | Dr 9000.00 |
| head, loan 2, still charged off (`head-loans-ledger-after-refused-fee.txt`) | 9000.00 | 9000.00 | 0.00 | Cr 9000.00 net | 0.00 | Dr 9000.00 |
| head, loan 1, after the undo | 9000.00 | 9000.00 | 0.00 | 0.00 | 0.00 | 0.00 |

(112601 shows the charge-off credit only because this product posts no disbursement journal
for the working-capital loan; the same shape as the earlier Fineract cases.) `m_wc_loan_transaction`
on base: disbursement 9,000.00 (type 1), charge-off 9,000.00 (type 27), discount fee 1,000.00
(type 44). Head: the first two only. The COB run on 2026-01-02 in the state-only scenario adds
no amortization to the charged-off loan on either side, so the 1,000.00 stays deferred.

### How it surfaces

The intended behaviour, written in the project's own Cucumber vocabulary and matching the
scenario the PR adds (`files/ChargedOffDiscountFeeProbe.feature`, scenario 1), run against
base:

```
✘ Then Adding Discount fee with "1000" amount on Working Capital loan account results an error with the following data:
      java.lang.AssertionError: Expected call to fail, but it succeeded with result: class PostWorkingCapitalLoanTransactionsResponse
```

and the state-only scenario 2, which adds the fee without asserting on it:

```
✘ When Admin undoes the charge-off on the Working Capital loan
      HTTP failed: status=403 ... Loan: 2 charge-off cannot be undone. User transaction was found after charge-off!
2 scenarios (2 failed)
```

Against head scenario 1 passes (403, `error.msg.wc.loan.is.charged.off`, undo succeeds, loan
`Active`, `chargedOff false`); scenario 2 stops at the fee step with the same 403, which is
the fix doing what it says (`files/evidence/head-probe.log`). The same base result with no
agent attached: `2 scenarios (2 failed)`, same two messages
(`files/evidence/base-noagent-probe.log`).

Consequence on base: any discount fee posted to a charged-off loan (a plain REST call, also
reachable through the batch API; the fee is normally posted against a disbursement) overstates the receivable
of a loan whose principal has already been written to loss, creates deferred revenue that
nothing will ever amortize, moves the maturity, and makes the charge-off irreversible until
someone reverses the fee by hand.

## Intended, confirmed by a recording ✅

- The refusal happens before any write: on head the only SQL after `makeDiscountFee` is the
  command-source audit update. Response 403 with `userMessageGlobalisationCode
  error.msg.wc.loan.is.charged.off` and `parameterName id`, as the PR's scenario asserts.
- Charge-off itself is unchanged: `s1_contract_loan1_chargeoff` on both sides posts the same
  two journal rows, 186 vs 190 events, 58 vs 57 SQL.
- Undo charge-off on head after the refused fee lifts the charge-off and reverses the four
  journal rows, loan back to `Active`, `chargedOffOnDate null`.
- The fee on a loan that is not charged off is unchanged by the diff (the new check is the
  only production line) and is not separately recorded here, see limits.

## Unintended 🔴

None. No trace moved in code the diff does not touch. The charge-off and undo requests have
the same shape on both sides apart from the consequence of the fee having or not having been
booked.

## Security

Nothing on the path is an authn/authz decision. Both sides authenticate the same way (`mifos`
basic auth, tenant header); the SQL touches the loan's own rows and its journal entries. Per
Fineract's `SECURITY.md` the in-scope surface is the REST API and its authorization, which
this PR does not alter. The defect is a missing state check on a permitted operation, not a
bypass.

## Coverage and limits

- One product (`WCLP_ACC_DEF_REV_AM`, accrual with deferred revenue amortization), one fee,
  same-day charge-off, PostgreSQL only. The PR's batch-API scenario (the same refusal through
  `/batches`, by external id) was not recorded.
- The two probe scenarios are not outcome-equivalent across sides by design: scenario 2 posts
  the fee without asserting on it so that base runs on to the undo, and on head it stops at
  the fee with the 403 the PR introduces. Head's undo recording therefore comes from
  scenario 1, base's from scenario 2.
- The discount fee on a loan that is not charged off, and `makeDiscountFeeAdjustment` (not
  touched by the diff), were not recorded on either side.
- The validator (`validateDiscountTransaction`) and `isOpen` sit in packages the
  `appmap.yml` does not record, so their passing on base is inferred from the writes that
  follow, not seen as calls.
- Run-to-run stability: the two fee requests in one base run are 248/79 and 244/77 events/SQL,
  the two head requests 86/35 and 84/34. Both sides were recorded once under the agent, base
  once more with no agent. The probe stands as the gold trace for this path
  (`files/manifest.yaml`).
- The gold-traces engine's `check --record` was not used: Fineract records on a separately
  started server driven by an E2E suite, so record, tree and ledger reads were run by hand
  (`files/tree.py`, `reproduce.sh`).

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, boot jar on base, start it under the
agent, real request, probe feature, ledger rows and request trees for both loans, repeat on
head. `AGENT=0 ./reproduce.sh` is the no-agent control. Sanitized recordings of the
charge-off, discount-fee and undo requests for both sides are under `files/traces/`.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
