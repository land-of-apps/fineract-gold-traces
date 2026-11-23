# Apache Fineract PR #6417, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. On the day a progressive loan
is re-aged with equal-amortization interest, its summary reports the fixed interest of every
future installment (0.71 on a 100.00 loan) as "unpaid payable not due", that is as interest
accrued so far, and the figure then only drops as installments fall due. Head counts each
period's fixed interest day by day (0 on the re-age day, 0.01 the next, 0.07 ten days in, 0 on
a due date). Nothing stored in the database differs between the sides.** ⚫→✅ on the one
finding, no 🔴.

| | |
| --- | --- |
| Upstream | [apache/fineract#6417](https://github.com/apache/fineract/pull/6417), FINERACT-2807 "Fix fixed interest scaling when in the middle of period". Fix commit `b20325cd3d` authored 2026-09-08 09:43 UTC, e2e commit `228cbb47b8` 2026-09-10 12:53 UTC, merged 2026-09-11 14:03 UTC |
| Base (2026-09-10 15:13 UTC) | `02b49e20fd9a0b705ddac74258fefe68e647cc61`, main before the PR (first parent of the merge, itself the merge of #6332) |
| Head (2026-09-11 14:03 UTC) | `4b95e9d5f576971e3e74fa20ab60edcf3ec01755`, main after the PR, the merge commit |
| Recorded on | 2026-09-22, both revisions on the same machine, same PostgreSQL 16 container, same agent, plus one base run with no agent |
| Diff | 8 files, +325/-14. Production: `EMICalculator#getOutstandingAmountsTillDate(model, date, boolean fixedInterestTillDate)` (new overload), `ProgressiveEMICalculator#scaleFixedInterestTillDate`, `RepaymentPeriod#calculateFixedInterestTillDate` and `prorateFixedInterest`, and one call site, `ProgressiveLoanSummaryDataProvider`, passing `true`. The rest: a unit test, a Feign reconciliation test, four Cucumber steps in two features |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS and by `curl` reads of `GET /loans/{id}`. No mocks anywhere on the path |

## The finding in one paragraph

A 100.00 loan at 7 percent, six monthly installments, daily interest, is disbursed on 1
January 2024, pays its first installment on 1 February and nothing after. On 15 March it is
re-aged into six new monthly installments from 1 April with
`reAgeInterestHandling EQUAL_AMORTIZATION_PAYABLE_INTEREST`: the 0.71 of interest then
outstanding is spread as fixed interest over the six new periods (0.12, 0.12, 0.12, 0.12,
0.12, 0.11). The loan summary has a bucket, `totalUnpaidPayableNotDueInterest`, for interest
accrued so far in the period that is not yet due. On base, the moment the re-age is posted,
`GET /loans/{id}` puts the whole 0.71 in that bucket: `ProgressiveEMICalculator#
getOutstandingAmountsTillDate(targetDate=2024-03-15)` returns `outstandingInterest EUR 0.71`,
and it goes on returning 0.71 on every day of the first re-aged period, 0.59 from 1 April and
0.47 from 1 May, that is the fixed interest of every installment not yet due, while the daily
accrual transactions underneath post 0.01 a day. On head the same request calls
`RepaymentPeriod#calculateFixedInterestTillDate(targetDate)` for each period and the bucket
follows the calendar: 0 on 15 March, 0.01 on 16 March (one day of seventeen), 0.07 on 25
March, 0.11 on 31 March, 0 on 1 April and again on 1 May when the period is due. The
transaction ledger and the repayment schedule read from PostgreSQL after the walk are the
same on both sides apart from row ids (`files/evidence/*-loan2-transactions-and-schedule.txt`).

Severity: low. The number is a reported figure on a read, no stored amount moves, and it is
wrong only for re-aged loans with equal-amortization interest. One caller other than the API
summary uses the same method: `fineract-investor`'s
`ExternalAssetOwnerTransferOutstandingInterestCalculation` adds this bucket to the due
interest when pricing a loan sold to an external asset owner, which would carry the
overstatement into a transfer amount. That caller is read from source only and was not
recorded here.

## The evidence

The project's own step, `Then Loan has 0.0 total unpaid payable not due interest`, added by
the PR at 15 March, fails on base
(`files/evidence/base-probe.log`, `runner_s1_loan1_summary_2024-03-15.appmap.json`):

```
✘ Then Loan has 0.0 total unpaid payable not due interest
  Wrong amount in Loan total unpaid payable not due interest. Actual amount is: 0.71 - But expected amount is: 0.0
2 scenarios (1 passed, 1 failed)
81 steps (66 passed, 14 skipped, 1 failed)
```

and passes on head with the 16 March, 25 March, 1 May and 2 September checks after it
(`2 scenarios (2 passed)`, `81 steps (81 passed)`). The same base result with no agent
attached (`files/evidence/base-noagent-probe.log`).

The day-by-day reads of the second loan (`files/evidence/{base,head}-loan2-summary-by-date.txt`,
`interestOutstanding`, `interestCharged`, `interestPaid` and `totalOutstanding` identical on
both sides at 0.71, 1.29, 0.58 and 84.28 throughout):

    business date   base   head   head reading
    15 March 2024   0.71   0      re-age day, nothing of the period elapsed
    16 March 2024   0.71   0.01   1 of 17 days of 0.12
    25 March 2024   0.71   0.07   10 of 17 days
    31 March 2024   0.71   0.11   16 of 17 days
    01 April 2024   0.59   0      installment due, next period starts
    16 April 2024   0.59   0.06   15 of 30 days
    01 May 2024     0.47   0      installment due

The request trees on the two sides (`files/evidence/{base,head}-summary-trees.txt`) share
`GET /loans/2 → computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod(businessDate) →
getSavedModel (2 SQL) → recalculateInterestForDate` and diverge at one call:

    BASE  ProgressiveEMICalculator#getOutstandingAmountsTillDate(targetDate=2024-03-16)
            -> OutstandingDetails(outstandingPrincipal=EUR 83.57, outstandingInterest=EUR 0.71)
          computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod -> 0.710000

    HEAD  ProgressiveEMICalculator#getOutstandingAmountsTillDate(targetDate=2024-03-16, fixedInterestTillDate=true)
            RepaymentPeriod#calculateFixedInterestTillDate(targetDate=2024-03-16) -> EUR 0.01
            RepaymentPeriod#calculateFixedInterestTillDate(targetDate=2024-03-16) -> EUR 0.00   (x5, later periods)
            -> OutstandingDetails(outstandingPrincipal=EUR 83.57, outstandingInterest=EUR 0.01)
          computeTotalUnpaidPayableNotDueInterestAmountOnActualPeriod -> 0.010000

## Intended, confirmed by a recording ✅

- The new overload is reached from the summary with `fixedInterestTillDate=true` on every
  read, and `calculateFixedInterestTillDate` runs once per repayment period (six calls) with
  the results above. Periods whose start is after the business date return 0.00, the period
  that is due on the business date returns its full fixed interest (0.12 on 1 May) and the
  summary then leaves it out of the bucket because it is due.
- The bucket is empty on the re-age day and on each due date, as the PR's own scenario asserts.
- Nothing else in the response moves: `interestOutstanding`, `interestCharged`,
  `interestPaid`, `totalOutstanding` and the repayment schedule are the same on both sides
  on every date walked.
- The re-age itself, the daily accruals and the accrual adjustment are unchanged: 29
  transaction rows from 14 March, identical amounts and interest portions on both sides.

## Unintended 🔴

None. The diff's only production call site is the summary provider, and the only trace
difference is under it.

## Security

Nothing on the path is an authn/authz decision. Both sides authenticate the same way (`mifos`
basic auth, tenant header); the SQL reads the loan's own model and product rows. Per Fineract's
`SECURITY.md` the in-scope surface is the REST API and its authorization, which this PR does
not alter. The defect is an arithmetic one in a reported figure.

## Coverage and limits

- One product (`LP2_ADV_PYMNT_INTEREST_DAILY_EMI_360_30_INTEREST_REFUND_INTEREST_RECALC_ACCRUAL_ACTIVITY`),
  one re-age shape (six monthly installments from 1 April, equal-amortization payable
  interest), PostgreSQL only. The PR's second feature change, `LoanReAmortizationAccruals`,
  was not recorded.
- `prorateFixedInterest` is private and is not recorded by the Java agent; its result is seen
  as the return value of `calculateFixedInterestTillDate`.
- `ExternalAssetOwnerTransferOutstandingInterestCalculation` (the investor module) calls the
  same summary method; it was located in the source and not exercised.
- The day-by-day reads were made with `curl`, not by a project step, so their recordings
  carry the request path and not a scenario name; they were selected by the `businessDate`
  parameter of the anchor call (`files/tree.py`).
- Run-to-run stability: the 15 March summary on loan 1 (runner) and loan 2 (curl) in the same
  base run both return 0.71 with 1134 and 1130 events; on head 0 with 1158 and 1156. Both
  sides were recorded once under the agent, base once more with no agent. The probe stands as
  the gold trace for this path (`files/manifest.yaml`).
- The gold-traces engine's `check --record` was not used: Fineract records on a separately
  started server driven by an E2E suite, so record, tree and database reads were run by hand
  (`files/tree.py`, `reproduce.sh`).

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, boot jar on base, start it under the
agent, real request, probe feature, day-by-day summary reads, transaction and schedule rows,
request trees, repeat on head. `AGENT=0 ./reproduce.sh` is the no-agent control. Sanitized
recordings of the summary reads on the re-age day, 16 March, 25 March, 1 April and 1 May for
both sides are under `files/traces/`.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
