# Interim: apache/fineract PR #6444, what is about to be investigated

Written before the base/head compare, per RUNBOOK Phase 8 stage 1.

## What the PR says it does

FINERACT-2790, "Fix negative balance on accelerated-maturity charge-off". When a progressive
loan with an auto down payment receives a second tranche and is charged off with accelerated
maturity on the same day, the rebuilt schedule shows a negative "balance of loan" (-150.0) on
the last installment. The PR keeps the same-day zero-length installment in the set the
schedule is rebuilt from, and adds the same-day disbursement to the period data when an
installment's principal exceeds the running balance.

## Changed decisions, ranked

No authn/authz decision changes. Data decisions, in order of blast radius:

1. `AdvancedPaymentScheduleTransactionProcessor#processLatestTransaction`, charge-off branch:
   which installments the schedule is rebuilt from. New private helper
   `keepInstallmentsStartingOnTransactionDate` adds installments with
   `fromDate == dueDate == transactionDate` that `Loan#getInstallmentsUpToTransactionDate`
   excluded. Feeds `LoanScheduleComponent#updateLoanSchedule`, which rewrites
   `m_loan_repayment_schedule` and, through `LoanBalanceService`, the `m_loan` summary row.
2. `LoanRepaymentScheduleService`: when building schedule period data, add the same-day
   disbursement if an installment's principal exceeds the running balance
   (`isPrincipalExceedingRunningBalance`). Read path (GET loan with schedule).

## Real tests being recorded

The E2E scenario the PR itself edits, run against the real server under the AppMap Java
agent with PostgreSQL in Docker:
`LoanReAgingEqualAmortization-Part3.feature`, "Re-aging considers the down payment
installment while add additional disbursement with following charge-off - UC6". Eight
requests kept as traces: create, approve, disburse 400, re-age, disburse 200, charge-off,
GET schedule, payoff.

Plus a probe feature (`files/ChargeOffProbe.feature`, tag `@AppMapProbe`) that repeats the
same setup and asserts the *intended* invariants in the project's own step vocabulary, so
the assertions are independent of the schedule table the PR rewrote:
`Loan status will be "ACTIVE"`, `Loan has 455.54 outstanding amount`, and the head
schedule table with installment 3 balance 50.0.

## Pre-existing defects (fail on base)

Both probe assertions fail on base with actual total outstanding **505.54**. The same
scenario's `m_loan` row carries `total_overpaid_derived = 50.00` while `m_loan_transaction`
ends at balance 450.00 before a 455.54 charge-off. The upstream feature on base is green
only because it asserts the -150.0 balance and says so in a comment.

To confirm in the compare: where in the charge-off call tree the 50.00 appears, whether it
is the omitted same-day installment, and that nothing else on the request changes between
base and head (call shape, SQL by table, GL postings).
