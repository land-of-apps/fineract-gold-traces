# Apache Fineract PR #6434, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. When a working-capital loan's
discount fee is adjusted down below the income already realized from it (1000 fee, 9.61
amortized, 995 adjustment, 5.00 left) and the loan is then charged off or written off before
the next close of business, base keeps the 9.61 as realized income for good: the terminal
transaction posts no correction, the balance row says `realized_income_from_discount_fee
9.61` on a 5.00 pool, `GET /working-capital-loans/{id}` reports `realizedIncome 9.61`, and
4.61 stays as a debit in the Deferred Interest Revenue liability account of a closed loan. A
COB a month later changes nothing. Head posts a 4.61 `DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT`
inside the charge-off or write-off, realized income becomes 5.00, the liability account is 0
and the 4.61 goes to the loss (charge-off) or written-off expense.** ⚫→✅ on the one
finding, no 🔴.

| | |
| --- | --- |
| Upstream | [apache/fineract#6434](https://github.com/apache/fineract/pull/6434), FINERACT-2455 "WC - Discount fee adjustment followed by charge-off or write-off before the next COB strands the income correction". Fix commit `645fa7ad8e` authored 2026-09-15 10:23 UTC, merged 2026-09-16 09:01 UTC |
| Base (2026-09-16 08:56 UTC) | `cb6195f6184f8074fbf2161bae2c91b8d2af32ee`, main before the PR (first parent of the merge, itself the merge of #6385) |
| Head (2026-09-16 09:01 UTC) | `6689f02bc25898a9fffa8aca81b1b6af4c7eee13`, main after the PR, the merge commit |
| Recorded on | 2026-09-22, both revisions on the same machine, same PostgreSQL 16 container, same agent, plus one base run with no agent |
| Diff | 5 production files, +224/-119 in Java, plus two Cucumber features. `WorkingCapitalLoanDiscountFeeAmortizationServiceImpl` gets `restateFinalDiscountFeeAmortization`, which computes the net pool (fee minus adjustments) against the net amortized amount and creates, reverses or updates a linked final `DISCOUNT_FEE_AMORTIZATION` or `DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT`, then `recalculateRealizedIncome`; `processFinalDiscountFeeAmortization` and the reprocessing service delegate to it; the accounting processor gains the adjustment direction (`postJournalEntriesForDiscountFeeAmortizationAdjustment`, `routeToExpense`) |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS. No mocks anywhere on the path |

## The finding in one paragraph

A working-capital loan (product `WCLP_ADVANCED_ACCOUNTING`, accrual accounting with deferred
revenue amortization) is disbursed for 9000 on 1 January 2026 with a 1000 discount fee, which
is booked to the Deferred Interest Revenue liability and amortized into Interest Income as
principal is repaid. A 50 repayment on 2 January and the COB of 3 January amortize 9.61. On 4
January the fee is adjusted by 995: the pool the loan may ever earn from is now 5.00, but 9.61
has been recognized. On the same day, before any COB, the loan is charged off (loan 5) or
written off (loan 6). On base the terminal transaction enters
`WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#processFinalDiscountFeeAmortization`
and leaves without creating anything (`files/evidence/base-terminal-trees.txt`): the
transaction list ends at the charge-off or write-off, the balance row keeps
`realized_income_from_discount_fee 9.61`, the API reports `realizedIncome 9.61` against
`discount 5.0`, and the ledger holds Deferred Interest Revenue at a 4.61 debit for a loan
that is closed (`files/evidence/base-loans-transactions-balances-journal.txt`). The COB of 4
February does not revisit it. On head the same request creates
`WorkingCapitalLoanTransaction#discountFeeAmortizationAdjustment(amount=4.61)`, posts it with
`routeToExpense=true` and recalculates the realized income to 5.00; the liability account
reads 0 and the loss account carries 8959.61 instead of 8955 (the write-off expense likewise).

Severity: medium. Stored amounts are wrong, not only a reported figure: an income account is
overstated by the stranded amount, a liability account carries a debit balance on a closed
loan, and the loss expense is understated by the same amount, until someone finds it by hand.
The amounts here are small because the probe uses one repayment; the stranded amount is
whatever had been amortized before the adjustment, so a fee adjusted late in a loan's life
strands most of it.

## The evidence

The PR's own scenarios (UC54, UC55, UC56, UC30) and the two probe scenarios all fail on base
(`files/evidence/base-probe.log`) and pass on head (`head-probe.log`):

```
✘ Then Working Capital Loan Transactions tab has a "DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT" transaction with date "04 January 2026" ...
    The number of journal entries for the transaction does not match the expected count! Expected: 2, Actual: 0
✘ Then Working capital loan account has the correct data:
    expected: ["5.0", "9005.0", "50.0", "5.0", "0.0", "0.0", "true"]
     but was: ["5.0", "9005.0", "50.0", "9.61", "0.0", "0.0", "true"]
6 scenarios (6 failed)
151 steps (108 passed, 37 skipped, 6 failed)
```

Head: `6 scenarios (6 passed)`, `151 steps (151 passed)`. The same base result with no agent
attached (`files/evidence/base-noagent-probe.log`).

The two probe loans after the terminal transaction and the COB of 4 February 2026, read from
PostgreSQL (`files/evidence/{base,head}-loans-transactions-balances-journal.txt`; type 45 =
DISCOUNT_FEE_AMORTIZATION, 46 = DISCOUNT_FEE_ADJUSTMENT, 47 = DISCOUNT_FEE_AMORTIZATION_ADJUSTMENT,
27 = charge-off, 6 = write-off):

    loan 5, charged off                    base                     head
    transactions after the 995 adjustment  27  8955.00              27  8955.00
                                                                    47     4.61
    realized_income_from_discount_fee      9.61                     5.00
    240005 Deferred Interest Revenue       4.61 debit               0.00
    404000 Interest Income                 9.61 credit              9.61 credit
    744007 Credit Loss/Bad Debt            8955.00 debit            8959.61 debit

    loan 6, written off                    base                     head
    transactions after the 995 adjustment  6   8955.00              6   8955.00
                                                                    47     4.61
    realized_income_from_discount_fee      9.61                     5.00
    240005 Deferred Interest Revenue       4.61 debit               0.00
    e4     Written off                     8955.00 debit            8959.61 debit

`total_discount_fee 1000`, `total_discount_fee_adjustment 995`, `principal 9005`,
`principal_paid 50` are the same on both sides. The no-agent base run has the same rows
(`base-noagent-loans-transactions-balances-journal.txt`).

The charge-off request trees (`files/evidence/{base,head}-terminal-trees.txt`) share
`POST /working-capital-loans/5/transactions → WorkingCapitalLoanChargeOffWriteServiceImpl#chargeOff(loanId=5)
→ WorkingCapitalLoanTransaction#chargeOff(amount=8955.00, transactionDate=2026-01-04)
→ WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#processFinalDiscountFeeAmortization()` and diverge under it:

    BASE  processFinalDiscountFeeAmortization()
            (returns, nothing created)                                    196 events, 200

    HEAD  processFinalDiscountFeeAmortization()
            WorkingCapitalLoanTransaction#discountFeeAmortizationAdjustment(amount=4.610000, transactionDate=2026-01-04)
            AccrualWithDeferredRevenueAmortizationAccountingProcessorForWorkingCapitalLoan
              #postJournalEntriesForDiscountFeeAmortizationAdjustment(routeToExpense=true)
            WorkingCapitalLoanDiscountFeeAmortizationServiceImpl#recalculateRealizedIncome()
                                                                              270 events, 200

The write-off trees (loan 6) have the same shape under `WorkingCapitalLoanWriteOffWriteServiceImpl#writeOff`
(256 vs 330 events). The 995 adjustment request itself is the same on both sides
(`makeDiscountFeeAdjustment → discountFeeAdjustment(amount=995) → postJournalEntriesForDiscountFeeAdjustment`,
268 events): the adjustment never touches the amortization already posted, on either side, so the
correction has to come from the terminal transaction or the next COB, and on base neither does it.

## Intended, confirmed by a recording ✅

- Charge-off and write-off on the same day as an adjustment that takes the pool below the
  realized income post a negative final correction of exactly the excess (4.61), routed to
  the loss or written-off expense, and realized income is re-derived from the transactions
  (5.00). Deferred revenue is 0 on a closed loan.
- The PR's own UC54, UC55, UC56 and UC30 pass on head: the correction is reversed and
  re-derived when the adjustment is undone on a charged-off loan, posted as a negative final
  correction for a backdated adjustment, and reversed with the write-off on undo, with the
  journal entries the scenarios list (`head-probe.log`).
- The 995 adjustment, the 50 repayment, the 9.61 amortization and the 8955 terminal amount
  are identical on both sides; the only added rows are the type 47 correction and its two
  journal entries.

## Unintended 🔴

None. The diff's production call sites are the terminal transactions, their undo and the
transaction reprocessing path, and the only trace differences are under
`processFinalDiscountFeeAmortization`.

## Security

Nothing on the path is an authn/authz decision. Both sides authenticate the same way (`mifos`
basic auth, tenant header). Per Fineract's `SECURITY.md` the in-scope surface is the REST API
and its authorization, which this PR does not alter. The defect is an accounting one.

## Coverage and limits

- One product (`WCLP_ADVANCED_ACCOUNTING`), one loan shape (9000, one 50 repayment, one 1000
  fee, one 995 adjustment), PostgreSQL only. The adjustment that leaves the pool above the
  realized income (positive final correction, 990.39 in the PR's UC55) is exercised by the
  PR's scenarios on head only, since base fails before it.
- `restateFinalDiscountFeeAmortization`, `ensureFinalCorrection` and `reverseLiveCorrections`
  are new on head; the Java agent records public methods of the configured packages and the
  correction shows as `discountFeeAmortizationAdjustment`, the accounting processor call and
  `recalculateRealizedIncome` under `processFinalDiscountFeeAmortization`.
- The COB of 4 February runs as a job and is not a request recording; its effect is read from
  the database rows (none, on both sides).
- Request recordings do not carry the query string, so a recording is identified by the
  handler class it runs (`files/tree.py`).
- Run-to-run stability: the two probe loans and the PR's four scenario loans in the same run
  give the same base numbers (9.61 realized, 4.61 stranded) on all six; both sides were
  recorded once under the agent, base once more with no agent. The probe stands as the gold
  trace for this path (`files/manifest.yaml`).
- The gold-traces engine's `check --record` was not used: Fineract records on a separately
  started server driven by an E2E suite, so record, tree and database reads were run by hand
  (`files/tree.py`, `reproduce.sh`).

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, boot jar on base, start it under the
agent, real request, probe feature, database rows per loan, request trees, repeat on head.
`AGENT=0 ./reproduce.sh` is the no-agent control. Sanitized recordings of the 995 adjustment,
the charge-off and the write-off for both sides are under `files/traces/`.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
