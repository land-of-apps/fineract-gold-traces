@WorkingCapital
@AppMapProbe
Feature: Working Capital Loan Write-off releases the deferred discount fee (AppMap probe, scenarios copied from the project feature at HEAD 3597c668)

  @AppMapProbe
  Scenario: write-off with unrealized discount fee, state only (completes on BASE and HEAD)
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Admin writes off the Working Capital loan on "03 January 2026"
    Then Working Capital loan status will be "CLOSED_WRITTEN_OFF"
    And Working Capital loan balance principalOutstanding is "0.0"
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    When Admin undoes the write-off on the Working Capital loan
    Then Working Capital loan status will be "ACTIVE"
    Then Admin closes the Working Capital loan with a full repayment on "04 February 2026"

  @AppMapProbe
  Scenario: Verify Working Capital Write-off: write-off releases remaining unrealized discount fee and undo restores it - UC24
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "02 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 9.61  |        |
      | INCOME    | 404000       | Interest Income           |       | 9.61   |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
    # --- write-off recognises the remaining deferred discount fee --- #
    And Admin writes off the Working Capital loan on "03 January 2026"
    Then Working Capital loan status will be "CLOSED_WRITTEN_OFF"
    And Working Capital loan balance principalOutstanding is "0.0"
    And Working Capital Loan has transactions:
      | transactionDate | type                      | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement              | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee              | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                 | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization | 9.61              |                  |                   |                       | false    |
      | 03 January 2026 | Close (as written-off)    | 9950.0            | 9950.0           | 0.0               | 0.0                   | false    |
      | 03 January 2026 | Discount Fee Amortization | 990.39            |                  |                   |                       | false    |
    Then Working Capital Loan Transactions tab has a "WRITE_OFF" transaction with date "03 January 2026" which has the following Journal entries:
      | Type    | Account code | Account name     | Debit  | Credit |
      | ASSET   | 112601       | Loans Receivable |        | 9950.0 |
      | EXPENSE | e4           | Written off      | 9950.0 |        |
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "03 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | e4           | Written off               |        | 990.39 |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               |
    # --- later COB on a written-off loan must not change anything --- #
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               |
    # --- undo write-off reverses the final amortization --- #
    When Admin undoes the write-off on the Working Capital loan
    Then Working Capital loan status will be "ACTIVE"
    And Working Capital Loan has transactions:
      | transactionDate | type                      | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement              | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee              | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                 | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization | 9.61              |                  |                   |                       | false    |
      | 03 January 2026 | Close (as written-off)    | 9950.0            | 9950.0           | 0.0               | 0.0                   | true     |
      | 03 January 2026 | Discount Fee Amortization | 990.39            |                  |                   |                       | true     |
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION" transaction with date "03 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | e4           | Written off               |        | 990.39 |
      | LIABILITY | 240005       | Deferred Interest Revenue |        | 990.39 |
      | EXPENSE   | e4           | Written off               | 990.39 |        |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
    Then Admin closes the Working Capital loan with a full repayment on "04 February 2026"

  @AppMapProbe
  Scenario: Verify Working Capital Write-off: write-off after charge-off does not amortize the discount fee twice and both undos restore income - UC27
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Admin charges off the Working Capital loan on "03 January 2026"
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "03 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               | true       |
    When Admin sets the business date to "04 January 2026"
    And Admin writes off the Working Capital loan on "04 January 2026"
    Then Working Capital loan status will be "CLOSED_WRITTEN_OFF"
    And Working Capital Loan has transactions:
      | transactionDate | type                      | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement              | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee              | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                 | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization | 9.61              |                  |                   |                       | false    |
      | 03 January 2026 | Charge-off                | 9950.0            | 9950.0           | 0.0               | 0.0                   | false    |
      | 03 January 2026 | Discount Fee Amortization | 990.39            |                  |                   |                       | false    |
      | 04 January 2026 | Close (as written-off)    | 9950.0            | 9950.0           | 0.0               | 0.0                   | false    |
    Then Working Capital Loan Transactions tab has a "WRITE_OFF" transaction with date "04 January 2026" which has the following Journal entries:
      | Type    | Account code | Account name         | Debit  | Credit |
      | EXPENSE | e4           | Written off          | 9950.0 |        |
      | EXPENSE | 744007       | Credit Loss/Bad Debt |        | 9950.0 |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               |
    # --- undo write-off keeps the charge-off amortization in place --- #
    When Admin undoes the write-off on the Working Capital loan
    Then Working Capital loan status will be "ACTIVE"
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               | true       |
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "03 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
    # --- undo charge-off reverses it --- #
    When Admin undoes the charge-off on the Working Capital loan
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION" transaction with date "03 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
      | LIABILITY | 240005       | Deferred Interest Revenue |        | 990.39 |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 990.39 |        |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               | false      |
    Then Admin closes the Working Capital loan with a full repayment on "04 January 2026"

