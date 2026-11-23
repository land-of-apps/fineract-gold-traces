@WorkingCapital
@AppMapProbe
Feature: Discount fee on a charged-off Working Capital loan (AppMap probe for apache/fineract PR 6431)

  @AppMapProbe
  Scenario: A charged-off loan refuses a new discount fee (contract asserted by the PR)
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct         | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ACC_DEF_REV_AM | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin charges off the Working Capital loan on "01 January 2026"
    Then Adding Discount fee with "1000" amount on Working Capital loan account results an error with the following data:
      | httpCode | message                          |
      | 403      | error.msg.wc.loan.is.charged.off |
    When Admin undoes the charge-off on the Working Capital loan
    Then Working capital loan account has the correct data:
      | status | chargedOff | chargedOffOnDate | discount |
      | Active | false      | null             | null     |

  @AppMapProbe
  Scenario: What a charged-off loan does with a discount fee it accepts (state only, completes where the fee is accepted)
    Given Admin sets the business date to "01 January 2026"
    And Admin creates a client with random data and creates-approves-disburses a working capital loan with the following data:
      | LoanProduct         | submittedOnDate | expectedDisbursementDate | principalAmount | totalPayment | periodPaymentRate | discount |
      | WCLP_ACC_DEF_REV_AM | 01 January 2026 | 01 January 2026          | 9000            | 100000       | 18                | 0        |
    And Admin charges off the Working Capital loan on "01 January 2026"
    And Admin adds Discount fee with "1000" amount on Working Capital loan account for last disbursement
    When Admin sets the business date to "02 January 2026"
    And Admin runs inline COB job for Working Capital Loan by loanId
    Then Working Capital loan status will be "ACTIVE"
    When Admin undoes the charge-off on the Working Capital loan
    Then Working capital loan account has the correct data:
      | status | chargedOff | chargedOffOnDate |
      | Active | false      | null             |
