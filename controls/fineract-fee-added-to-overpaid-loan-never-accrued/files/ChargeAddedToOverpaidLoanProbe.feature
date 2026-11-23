@SerialChargeAccrualConfig
@WorkingCapital
Feature: Working Capital charge added to an overpaid loan, due-date accrual mode

  Scenario: Probe 1, fee smaller than the overpayment: the loan stays OVERPAID, the fee is settled, and its income must be recognized
    Given Admin sets the business date to "01 September 2028"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct         | submittedOnDate   | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ACC_DEF_REV_AM | 01 September 2028 | 01 September 2028        | 9000            | 100000       | 18                | 0        |
    When Global config "charge-accrual-date" value set to "due-date"
    And Admin sets the business date to "05 September 2028"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Customer makes repayment on "05 September 2028" with 9100.0 transaction amount on Working Capital loan
    Then Working Capital loan status will be "OVERPAID"
    And Admin adds "WORKING_CAPITAL_SPECIFIED_DUE_DATE_FEE" specified due date charge to working capital loan with "20 September 2028" due date and 40.0 transaction amount
    Then Working Capital loan status will be "OVERPAID"
    And Working Capital Loan charge balances has the following data:
      | Fee Amount | Fee Outstanding | Fee Paid | Penalty Amount | Penalty Outstanding | Penalty Paid |
      | 40.0       | 0.0             | 40.0     | 0.0            | 0.0                 | 0.0          |
    # The due date passes and COB runs twice, the loan is still on the books as OVERPAID.
    When Admin sets the business date to "21 September 2028"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Admin sets the business date to "22 September 2028"
    And Admin runs inline COB job for Working Capital Loan by loanId
    # Invariant: a settled fee on an accrual-accounting product has an accrual, by its due date at the latest.
    Then Working Capital Loan Transactions tab has a "ACCRUAL" transaction with date "05 September 2028" which has the following Journal entries:
      | Type   | Account code | Account name            | Debit | Credit |
      | ASSET  | 112603       | Interest/Fee Receivable | 40.0  |        |
      | INCOME | 404007       | Fee Income              |       | 40.0   |
    And Working Capital Loan has transactions:
      | transactionDate   | type         | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 September 2028 | Disbursement | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 05 September 2028 | Repayment    | 9100.0            | 9000.0           | 40.0              | 0.0                   | false    |
      | 05 September 2028 | Accrual      | 40.0              | 0.0              | 40.0              | 0.0                   | false    |

  Scenario: Probe 2, control, fee larger than the overpayment: the loan reopens and the due-date COB sweep reaches it
    Given Admin sets the business date to "01 October 2028"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct         | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ACC_DEF_REV_AM | 01 October 2028 | 01 October 2028          | 9000            | 100000       | 18                | 0        |
    When Global config "charge-accrual-date" value set to "due-date"
    And Admin sets the business date to "05 October 2028"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Customer makes repayment on "05 October 2028" with 9030.0 transaction amount on Working Capital loan
    Then Working Capital loan status will be "OVERPAID"
    And Admin adds "WORKING_CAPITAL_SPECIFIED_DUE_DATE_FEE" specified due date charge to working capital loan with "20 October 2028" due date and 40.0 transaction amount
    Then Working Capital loan status will be "ACTIVE"
    When Admin sets the business date to "21 October 2028"
    And Admin runs inline COB job for Working Capital Loan by loanId
    Then Working Capital Loan Transactions tab has a "ACCRUAL" transaction with date "20 October 2028" which has the following Journal entries:
      | Type   | Account code | Account name            | Debit | Credit |
      | ASSET  | 112603       | Interest/Fee Receivable | 40.0  |        |
      | INCOME | 404007       | Fee Income              |       | 40.0   |
