# Apache Fineract PR #6444, reviewed from its runtime behavior

**Verdict: the PR fixes a latent accounting defect that was live on base, does what it says,
and the recordings show nothing else changed.** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [apache/fineract#6444](https://github.com/apache/fineract/pull/6444), FINERACT-2790. Fix commit `0a14bcc` authored 2026-09-15 09:34 UTC, merged 2026-09-15 12:05 UTC |
| Base (2026-09-14 17:14 UTC) | `d8e9014df3b90acdd982e6ed8d0ea69679636acd`, main before the PR, the commit the PR was built on |
| Head (2026-09-15 12:05 UTC) | `fc04c60951247ae70b7a3feb979f41945ba8c224`, main after the PR, the merge commit |
| Recorded on | 2026-09-21, both revisions on the same machine, same PostgreSQL 16 container, same agent |
| Diff | 3 files, +58/-4: `AdvancedPaymentScheduleTransactionProcessor`, `LoanRepaymentScheduleService`, one Cucumber feature |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS. No mocks anywhere on the path |

## The finding in one paragraph

A progressive loan with an auto down payment takes a second tranche and is charged off on
the same day. On base the charge-off rebuilds the repayment schedule from only three of the
four installments, dropping the same-day down-payment installment (a zero-length installment
whose `fromDate == dueDate == transactionDate`). The 50.00 down payment that was actually paid
that morning now has no installment to belong to, so the loan summary records it as a **50.00
overpayment** on a loan that simultaneously reports **505.54 outstanding**, while the
transaction ledger and the general ledger both say 455.54. The loan is 50.00 wrong in two
directions at once, in the row every report, statement and API summary reads. Head keeps the
fourth installment and the overpayment goes to 0.00. Nothing else on the charge-off path
changed.

## Base 2026-09-14 17:14 UTC ⚫ defect present, head 2026-09-15 12:05 UTC ✅ fixed

### What the trace shows (POST /loans/{id}/transactions?command=charge-off, accelerated maturity)

Same call chain on both sides:
`LoanTransactionsApiResource#executeLoanTransaction → LoanWritePlatformServiceJpaRepositoryImpl#chargeOff → ReprocessLoanTransactionsServiceImpl#reprocessTransactions → AdvancedPaymentScheduleTransactionProcessor#reprocessProgressiveLoanTransactions → #processLatestTransaction`

The two sides diverge at one call, 12 lines apart in the tree
(`files/evidence/{base,head}-chargeoff-tree-excerpt.txt`):

```
base  Loan#getInstallmentsUpToTransactionDate(2026-06-10) → [3 installments]
      LoanScheduleComponent#updateLoanSchedule
        LoanRepaymentScheduleInstallment#copyFrom   ×3
        ...LoanBalanceService#calculateTotalOverpayment → EUR 50.00

head  Loan#getInstallmentsUpToTransactionDate(2026-06-10) → [4 installments]
      LoanScheduleComponent#updateLoanSchedule
        LoanRepaymentScheduleInstallment#copyFrom   ×4
        ...LoanBalanceService#calculateTotalOverpayment → EUR 0.00
```

`calculateTotalOverpayment` sums the two down-payment transactions (100.00 + 50.00) and
subtracts `getPrincipalCompleted` over the installments it was handed. With three
installments only the first down payment has a home, so 50.00 is left over and booked as
overpaid. That is the whole defect, and it is one line in a tree that is 2,884 events deep.

### What the database shows after charge-off (`files/evidence/*.txt`)

`m_loan`, the summary row the API and reports read:

| | status | overpaid | principal repaid | principal outstanding | total outstanding |
| --- | --- | --- | --- | --- | --- |
| base | 300 active, charged off | **50.00** | 100.00 | **500.00** | **505.54** |
| head | 300 active, charged off | null | 150.00 | 450.00 | 455.54 |

`m_loan_transaction` on base, the same loan (`base-m_loan_transaction.txt`): disburse 400,
down payment 100 → balance 300, re-age 305.54, disburse 200 → 500, down payment 50 →
**450**, accrual 5.54, charge-off **455.54**. The ledger already knew the answer.

`acc_gl_journal_entry` for the charge-off is identical on both sides: Loans Receivable
450.00 and Interest Receivable 5.54 credited, Credit Loss 450.00 and Interest Income
Charge Off 5.54 debited. So on base the GL wrote off 450.00 of principal while the loan
summary carried 500.00 outstanding plus a 50.00 overpayment on the same row.

### How it surfaces

The intended invariants, written as ordinary steps of the project's own Cucumber
vocabulary (`files/ChargeOffProbe.feature`), run against base:

```
✘ Then Loan has 455.54 outstanding amount
      Wrong amount in Loan total outstanding. Actual amount is: 505.54
✘ Then Loan has 0.0 overpaid amount
      Wrong amount in Loan total outstanding. Actual amount is: 505.54
```

Against head: outstanding 455.54, status ACTIVE, schedule installment 3 balance 50.0 (was
-150.0), all pass. The upstream feature file on base was green only because it asserted the
`-150.0` balance with a comment saying it was "the current behaviour, not the intended one".

Consequence on base: a charged-off loan shows a 50.00 credit owed to the customer that does
not exist, and 50.00 more outstanding than the ledger and the GL agree on. A payoff of
455.54 closes the loan on both sides (`08_payoff`, status 600), which confirms the 505.54
was never real money. It was a summary that disagreed with its own ledger.

## Intended, confirmed by a recording ✅

- The change is confined to the charge-off reprocessing path. Outside
  `getInstallmentsUpToTransactionDate → updateLoanSchedule`, the base and head call trees
  are the same shape: 2,884 vs 2,924 events, the 40 extra being the fourth `copyFrom` and
  the installment getters it pulls in.
- SQL on the charge-off request is the same set of statements on both sides, table by
  table: 11 deletes and 1 insert and 5 updates on `m_loan_repayment_schedule`, 2 inserts
  and 4 updates on `m_loan_transaction`, 3 updates on `m_loan`, 6 inserts on
  `acc_gl_journal_entry`. One fewer `SELECT` on
  `m_loan_transaction_repayment_schedule_mapping` (17 → 16) on head.
- Create, approve, disburse 400, re-age, disburse 200: byte-for-byte the same event
  counts on both sides (the fix is not reached until charge-off).
- `LoanRepaymentScheduleService#isPrincipalExceedingRunningBalance`, the PR's second
  change, is not reached by this scenario on head (the same-day tranche does not make an
  installment's principal exceed the running balance here). It is guarded by a condition
  the scenario does not trigger, so the recordings can say it did no harm on this path,
  not that it is correct.

## Unintended 🔴

None. No guard stopped running, no trace moved in code the diff does not touch, no
pinned behavior flipped from pass to fail.

## Security

Nothing on the path is an authn/authz decision. The request is authenticated the same way
on both sides (`mifos` basic auth, tenant header), the SQL touches only the loan's own rows,
and the GL postings are unchanged. Per Fineract's `SECURITY.md` the in-scope surface is the
REST API and its authorization, and this PR does not alter either.

## Coverage and limits

- One scenario, one product configuration (`LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY`).
  Charge-off without accelerated maturity, without auto down payment, and with the
  second tranche on a later day were not recorded. The base method already handled those
  (the `isFirstNormalInstallment` clause) and the PR does not claim to change them.
- The Java agent records public methods only, so the new private helper
  `keepInstallmentsStartingOnTransactionDate` never appears by name. Its effect is visible
  as the list size (3 → 4) and the fourth `copyFrom`. The recorded return value of
  `getInstallmentsUpToTransactionDate` on head already shows four entries, which means the
  agent rendered the list after the helper appended to it, not at the return instant. Worth
  a note to Rafal: return values of mutable collections are captured late.
- Run-to-run stability: the charge-off request was recorded four times on base (feature
  run plus three probe scenarios) and three times on head. Every base recording is 2,884
  events with overpayment 50.00, and every head recording is 2,924 events with 0.00. The
  probe therefore stands as the gold trace for this path. `manage.mjs check --record` was
  not used, see below.
- `bin/foresight-pr.mjs` was not run end to end. It records head through
  `manage.mjs update --record`, which drives a test command in-process; Fineract's E2E
  suite records on a separately started server under `-javaagent`, and the compare side
  rebuilds a 230 MB boot jar per revision (~2 min). The runbook needs a "server-side
  recording" mode: start/stop hooks around the record command, or a manifest entry whose
  record command is a script. Everything the helper would have produced (coverage of the
  changed symbols, per-trace SQL delta, INTERIM then REPORT, `appmap query ui`) was done
  by hand and is in this directory.

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, build the boot jar on base, start
it under the agent, run the probe feature, copy the charge-off recording, repeat on head,
then `appmap index` and `appmap query tree ... | grep -A12 getInstallmentsUpToTransactionDate`.
Sanitized recordings of the charge-off and payoff requests for both sides are under
`files/traces/`; `python3 files/compare.py 06_chargeoff` prints the return values and the
SQL table above.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
