@AppMapProbe
Feature: FINERACT-2790 probe: loan money state right after an accelerated-maturity charge-off

  Scenario: status and outstanding after charge-off
    When Admin sets the business date to "21 April 2026"
    When Admin creates a client with random data
    When Admin set "LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY" loan product "DEFAULT" transaction type to "LAST_INSTALLMENT" future installment allocation rule
    When Admin creates a fully customized loan with the following data:
      | LoanProduct                                                                                        | submitted on date | with Principal | ANNUAL interest rate % | interest type     | interest calculation period | amortization type  | loanTermFrequency | loanTermFrequencyType | repaymentEvery | repaymentFrequencyType | numberOfRepayments | graceOnPrincipalPayment | graceOnInterestPayment | interest free period | Payment strategy            |
      | LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY | 21 April 2026     | 600            | 9.99                   | DECLINING_BALANCE | DAILY                       | EQUAL_INSTALLMENTS | 3                 | MONTHS                | 1              | MONTHS                 | 3                  | 0                       | 0                      | 0                    | ADVANCED_PAYMENT_ALLOCATION |
    And Admin successfully approves the loan on "21 April 2026" with "600" amount and expected disbursement date on "21 April 2026"
    When Admin successfully disburse the loan on "21 April 2026" with "400" EUR transaction amount
    When Admin sets the business date to "10 June 2026"
#  --- re-age loan --- #
    When Admin creates a Loan re-aging transaction with the following data:
      | frequencyNumber | frequencyType | startDate    | numberOfInstallments | reAgeInterestHandling             |
      | 1               | MONTHS        | 10 July 2026 | 10                   | EQUAL_AMORTIZATION_FULL_INTEREST  |
    When Admin successfully disburse the loan on "10 June 2026" with "200" EUR transaction amount
    And Admin does charge-off the loan on "10 June 2026"
    Then Loan marked as charged-off on "10 June 2026"
    Then Loan status will be "ACTIVE"
    Then Loan has 455.54 outstanding amount

  Scenario: schedule after charge-off (HEAD expectation)
    When Admin sets the business date to "21 April 2026"
    When Admin creates a client with random data
    When Admin set "LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY" loan product "DEFAULT" transaction type to "LAST_INSTALLMENT" future installment allocation rule
    When Admin creates a fully customized loan with the following data:
      | LoanProduct                                                                                        | submitted on date | with Principal | ANNUAL interest rate % | interest type     | interest calculation period | amortization type  | loanTermFrequency | loanTermFrequencyType | repaymentEvery | repaymentFrequencyType | numberOfRepayments | graceOnPrincipalPayment | graceOnInterestPayment | interest free period | Payment strategy            |
      | LP2_ADV_PYMNT_INT_DAILY_EMI_360_30_INT_RECALC_DAILY_MULTIDISB_AUTO_DOWNPAYMENT_ACCELERATE_MATURITY | 21 April 2026     | 600            | 9.99                   | DECLINING_BALANCE | DAILY                       | EQUAL_INSTALLMENTS | 3                 | MONTHS                | 1              | MONTHS                 | 3                  | 0                       | 0                      | 0                    | ADVANCED_PAYMENT_ALLOCATION |
    And Admin successfully approves the loan on "21 April 2026" with "600" amount and expected disbursement date on "21 April 2026"
    When Admin successfully disburse the loan on "21 April 2026" with "400" EUR transaction amount
    When Admin sets the business date to "10 June 2026"
#  --- re-age loan --- #
    When Admin creates a Loan re-aging transaction with the following data:
      | frequencyNumber | frequencyType | startDate    | numberOfInstallments | reAgeInterestHandling             |
      | 1               | MONTHS        | 10 July 2026 | 10                   | EQUAL_AMORTIZATION_FULL_INTEREST  |
    When Admin successfully disburse the loan on "10 June 2026" with "200" EUR transaction amount
    And Admin does charge-off the loan on "10 June 2026"
    Then Loan marked as charged-off on "10 June 2026"
    Then Loan Repayment schedule has 4 periods, with the following data for periods:
      | Nr | Days | Date          | Paid date     | Balance of loan | Principal due | Interest | Fees | Penalties | Due    | Paid  | In advance | Late | Outstanding |
      |    |      | 21 April 2026 |               | 400.0           |               |          | 0.0  |           | 0.0    | 0.0   |            |      |             |
      | 1  | 0    | 21 April 2026 | 21 April 2026 | 300.0           | 100.0         | 0.0      | 0.0  | 0.0       | 100.0  | 100.0 | 0.0        | 0.0  | 0.0         |
      | 2  | 30   | 21 May 2026   | 10 June 2026  | 300.0           | 0.0           | 0.0      | 0.0  | 0.0       | 0.0    | 0.0   | 0.0        | 0.0  | 0.0         |
      |    |      | 10 June 2026  |               | 200.0           |               |          | 0.0  |           | 0.0    | 0.0   |            |      |             |
      | 3  | 20   | 10 June 2026  |               | 50.0            | 450.0         | 5.54     | 0.0  | 0.0       | 455.54 | 0.0   | 0.0        | 0.0  | 455.54      |
      | 4  | 0    | 10 June 2026  | 10 June 2026  | 0.0             | 50.0          | 0.0      | 0.0  | 0.0       | 50.0   | 50.0  | 0.0        | 0.0  | 0.0         |
    Then Loan Repayment schedule has the following data in Total row:
      | Principal due | Interest | Fees | Penalties | Due    | Paid  | In advance | Late | Outstanding |
      | 600.0         | 5.54     | 0.0  | 0.0       | 605.54 | 150.0 | 0.0        | 0.0  | 455.54      |
