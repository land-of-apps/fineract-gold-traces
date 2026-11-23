@SerialChargeAccrualConfig
@WorkingCapital
@AppMapProbe
Feature: Working-capital discount-fee adjustment followed by charge-off or write-off before the next COB (AppMap probe for apache/fineract PR 6434)

  # The three scenarios the PR adds, verbatim (UC54, UC55 from WorkingCapitalLoanChargeOffAccounting.feature, UC30 from WorkingCapitalLoanWriteOff.feature).
  Scenario: Verify Working Capital charge-off accounting: same-day discount fee adjustment below realized income posts amortization adjustment - UC54
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
    # --- Discount fee adjustment drops net discount below already realized income; no COB before charge-off --- #
    When Admin sets the business date to "04 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "04 January 2026" on Working Capital loan account for last discount
    And Admin charges off the Working Capital loan on "04 January 2026"
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 04 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Charge-off                           | 8955.0            | 8955.0           | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | false    |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               |
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               |
    When Admin undoes the charge-off on the Working Capital loan
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |       | 4.61   |
      | LIABILITY | 240005       | Deferred Interest Revenue | 4.61  |        |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 04 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Charge-off                           | 8955.0            | 8955.0           | 0.0               | 0.0                   | true     |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | true     |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 9.61           | 0.0              | 0.0               |
    Then Admin closes the Working Capital loan with a full repayment on "04 February 2026"

  Scenario: Verify Working Capital charge-off accounting: undo of same-day discount fee adjustment on charged-off loan re-derives the final discount fee correction - UC55
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
    # --- Discount fee adjustment drops net discount below already realized income; same-day charge-off posts the -4.61 correction --- #
    When Admin sets the business date to "04 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "04 January 2026" on Working Capital loan account for last discount
    And Admin charges off the Working Capital loan on "04 January 2026"
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               | true       |
    # --- undo the discount fee adjustment: the pool is back to 1000 on a still charged-off loan, so the final correction must be
    # --- re-derived to +990.39 (the -4.61 adjustment reversed, the remaining 990.39 pushed to charge-off expense as in UC51) --- #
    When Admin undo the last Discount fee adjustment on Working Capital loan account
    Then Working capital loan account has the correct data:
      | discount | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 1000.0   | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               | true       |
    Then Working Capital Loan Transactions tab has a "CHARGE_OFF" transaction with date "04 January 2026" which has the following Journal entries:
      | Type    | Account code | Account name         | Debit  | Credit |
      | EXPENSE | 744007       | Credit Loss/Bad Debt | 8955.0 |        |
      | ASSET   | 112601       | Loans Receivable     |        | 8955.0 |
      | EXPENSE | 744007       | Credit Loss/Bad Debt |        | 8955.0 |
      | ASSET   | 112601       | Loans Receivable     | 8955.0 |        |
      | EXPENSE | 744007       | Credit Loss/Bad Debt | 9950.0 |        |
      | ASSET   | 112601       | Loans Receivable     |        | 9950.0 |
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |       | 4.61   |
      | LIABILITY | 240005       | Deferred Interest Revenue | 4.61  |        |
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 04 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | true     |
      | 04 January 2026 | Charge-off                           | 9950.0            | 9950.0           | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | true     |
      | 04 January 2026 | Discount Fee Amortization            | 990.39            |                  |                   |                       | false    |
    Then Admin closes the Working Capital loan with all obligations met with a full repayment on "04 January 2026"

  Scenario: Verify Working Capital charge-off accounting: backdated discount fee adjustment below realized income on charged-off loan posts the negative final correction - UC56
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
    # --- Charge-off first: the full unreleased discount (1000 - 9.61 = 990.39) moves to charge-off expense --- #
    When Admin sets the business date to "04 January 2026"
    And Admin charges off the Working Capital loan on "04 January 2026"
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 10000.0   | 50.0               | 1000.0         | 0.0              | 0.0               | true       |
    # --- Backdated discount fee adjustment (before the charge-off date) drops net discount to 5.00 while 9.61 is already realized:
    # --- the reprocess must replace the +990.39 final amortization with a -4.61 correction, not just reverse it --- #
    When Admin sets the business date to "05 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "03 January 2026" on Working Capital loan account for last discount
    Then Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               | true       |
    Then Working Capital Loan Transactions tab has a "CHARGE_OFF" transaction with date "04 January 2026" which has the following Journal entries:
      | Type    | Account code | Account name         | Debit  | Credit |
      | EXPENSE | 744007       | Credit Loss/Bad Debt | 9950.0 |        |
      | ASSET   | 112601       | Loans Receivable     |        | 9950.0 |
      | EXPENSE | 744007       | Credit Loss/Bad Debt |        | 9950.0 |
      | ASSET   | 112601       | Loans Receivable     | 9950.0 |        |
      | EXPENSE | 744007       | Credit Loss/Bad Debt | 8955.0 |        |
      | ASSET   | 112601       | Loans Receivable     |        | 8955.0 |
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit  | Credit |
      | LIABILITY | 240005       | Deferred Interest Revenue | 990.39 |        |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      |        | 990.39 |
      | LIABILITY | 240005       | Deferred Interest Revenue |        | 990.39 |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 990.39 |        |
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | 744007       | Credit Loss/Bad Debt      | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 03 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Charge-off                           | 8955.0            | 8955.0           | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Discount Fee Amortization            | 990.39            |                  |                   |                       | true     |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | false    |
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               | true       |
    Then Admin closes the Working Capital loan with all obligations met with a full repayment on "04 February 2026"

  Scenario: Verify Working Capital Write-off: same-day discount fee adjustment below realized income posts amortization adjustment - UC30
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 10000.0   | 50.0               | 9.61           | 990.39           | 0.0               |
# --- Discount fee adjustment drops net discount below already realized income; no COB before write-off --- #
    When Admin sets the business date to "04 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "04 January 2026" on Working Capital loan account for last discount
    And Admin writes off the Working Capital loan on "04 January 2026"
    Then Working Capital loan status will be "CLOSED_WRITTEN_OFF"
    Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | e4           | Written off               | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 04 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Close (as written-off)               | 8955.0            | 8955.0           | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | false    |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               |
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               |
    When Admin undoes the write-off on the Working Capital loan
    Then Working Capital loan status will be "ACTIVE"
    Then Working Capital Loan Transactions tab has a reversed "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" which has the following Journal entries:
      | Type      | Account code | Account name              | Debit | Credit |
      | EXPENSE   | e4           | Written off               | 4.61  |        |
      | LIABILITY | 240005       | Deferred Interest Revenue |       | 4.61   |
      | EXPENSE   | e4           | Written off               |       | 4.61   |
      | LIABILITY | 240005       | Deferred Interest Revenue | 4.61  |        |
    And Working Capital Loan has transactions:
      | transactionDate | type                                 | transactionAmount | principalPortion | feeChargesPortion | penaltyChargesPortion | reversed |
      | 01 January 2026 | Disbursement                         | 9000.0            | 9000.0           | 0.0               | 0.0                   | false    |
      | 01 January 2026 | Discount Fee                         | 1000.0            | 1000.0           | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Repayment                            | 50.0              | 50.0             | 0.0               | 0.0                   | false    |
      | 02 January 2026 | Discount Fee Amortization            | 9.61              |                  |                   |                       | false    |
      | 04 January 2026 | Discount Fee Adjustment              | 995.0             | 995.0            | 0.0               | 0.0                   | false    |
      | 04 January 2026 | Close (as written-off)               | 8955.0            | 8955.0           | 0.0               | 0.0                   | true     |
      | 04 January 2026 | Discount Fee Amortization Adjustment | 4.61              |                  |                   |                       | true     |
    And Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 9.61           | 0.0              | 0.0               |
    Then Admin closes the Working Capital loan with a full repayment on "04 February 2026"

  # Probe-only: the same two set-ups stopped right after the terminal event, so the end-of-scenario database state is the
  # state the issue describes (no undo, no later repayment).
  @AppMapProbe
  Scenario: Probe: discount fee adjustment then same-day charge-off, stopped after the charge-off
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    When Admin sets the business date to "04 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "04 January 2026" on Working Capital loan account for last discount
    And Admin charges off the Working Capital loan on "04 January 2026"
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    Then Working capital loan account has the correct data:
      | discount | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount | chargedOff |
      | 5.0      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               | true       |

  @AppMapProbe
  Scenario: Probe: discount fee adjustment then same-day write-off, stopped after the write-off
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct              | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ADVANCED_ACCOUNTING | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Customer makes repayment on "02 January 2026" with 50 transaction amount on Working Capital loan
    And Admin sets the business date to "03 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    When Admin sets the business date to "04 January 2026"
    And Admin adds Discount fee adjustment with "995" amount on transaction date "04 January 2026" on Working Capital loan account for last discount
    And Admin writes off the Working Capital loan on "04 January 2026"
    When Admin sets the business date to "04 February 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    Then Working capital loan account has the correct data:
      | principal | totalPaidPrincipal | realizedIncome | unrealizedIncome | overpaymentAmount |
      | 9005.0    | 50.0               | 5.0            | 0.0              | 0.0               |
