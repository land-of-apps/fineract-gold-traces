# Apache Fineract PR #6332, reviewed from its runtime behavior

**Verdict: the PR closes a latent defect that was live on base. A fee added to a working-capital
loan that is already overpaid is settled at once from the overpayment (the balance row moves 40
from `overpayment_amount` to `fee_paid`), the loan stays `OVERPAID`, and on base its income is
never recognized: the add posts no accrual because the site runs charge accrual by due date, and
the close-of-business job never visits an overpaid loan, so the due-date sweep never reaches it
either. The fee is collected and there is no `ACCRUAL` transaction, no Fee Income and no fee
receivable movement, on the day, on the due date, or after. Head accrues the 40 inside the add
request, through the closure path (`accrueOnClosure → processClosureAccruals`), and the
`ACCRUAL` row and its two journal entries appear.** ⚫→✅ on the one finding, no 🔴.

| | |
| --- | --- |
| Upstream | [apache/fineract#6332](https://github.com/apache/fineract/pull/6332), FINERACT-2455 "WC - Real-time accrual posting for charges - E2E tests". Feature commit `5c53d86947` authored 2026-09-04 09:26 CEST, merged 2026-09-10 17:13 CEST |
| Base (2026-09-09 21:49 CEST) | `f5ff16756975a60c2518ad6bc3a5dcad573d4b65`, main before the PR (first parent of the merge, itself the merge of #6413) |
| Head (2026-09-10 17:13 CEST) | `02b49e20fd`, main after the PR, the merge commit |
| Recorded on | 2026-09-22, both revisions on the same machine, same PostgreSQL 16 container, same agent, plus one base run with no agent |
| Diff | 6 production files, +467/-23 overall (361 of them in a Cucumber feature). `WorkingCapitalLoanChargeAccrualService` gets the `wcl-charge-accrual-time` switch (`EOD`, the default, or `real-time`), `processOnChargeAdded` accrues only in real-time mode, `processDueDateAccruals` becomes `processChargeAccrualsOnCOB` and honours `charge-accrual-date`, and `WorkingCapitalLoanChargeWritePlatformServiceImpl#addCharge` now calls `accrueOnClosure` after `processOnChargeAdded`. One Liquibase change set seeds the new configuration row |
| Stack | Java 25, Spring Boot, PostgreSQL 16 in Docker, AppMap Java agent 1.30.1, AppMap CLI 3.203.0 |
| Recorded | the real server (`fineract-provider` boot jar with `-javaagent`), driven by the project's own Cucumber E2E runner over HTTPS. No mocks anywhere on the path |

## The finding in one paragraph

A working-capital loan (product `WCLP_ACC_DEF_REV_AM`, accrual accounting) is disbursed for
9000 on 1 September 2028. The site sets `charge-accrual-date` to `due-date`, the mode in which a
charge is accrued by the COB job when its due date arrives rather than when it is added. On 5
September the customer repays 9100: the loan is `OVERPAID` by 100 and the repayment request
already runs `accrueOnClosure` with nothing to accrue. The same day a 40 specified-due-date fee
due 20 September is added. Both sides settle it from the overpayment at once: `fee_paid 40`,
`overpayment_amount 60`, status still `OVERPAID`, 200. On base the add request runs
`processOnChargeAdded` and returns without an accrual (due-date mode). The COB job on 21 and 22
September, after the due date, does not process the loan at all: its recording is 74 events and
one `m_wc_loan` select, against 294 events and `processDueDateAccruals(businessDate=...)` for an
active loan, because an overpaid loan is outside the job's working set. So the fee stays
collected and unrecognized: two transactions on the loan (disbursement, repayment), no `ACCRUAL`
row, Fee Income 0, Interest/Fee Receivable 0 (`files/evidence/base-loans-transactions-balances-journal.txt`).
On head the add request continues into `accrueOnClosure(closingDate=2028-09-05) →
processClosureAccruals → WorkingCapitalLoanTransaction#accrual(amount=40.0,
transactionDate=2028-09-05)` (226 events against 144), and the loan carries the `ACCRUAL` row
with Interest/Fee Receivable debit 40 and Fee Income credit 40.

Severity: medium. Money is collected from the customer and never reaches the income account, on
a loan the COB will not visit again, so nothing catches up later. The gap opens whenever a fee
or penalty smaller than the overpayment is added to an overpaid loan on a site that accrues by
due date (the mode the project's own accrual feature exercises), and the amount is the whole
charge.

## The evidence

Probe 1 fails on base and passes on head, probe 2 (the control) passes on both
(`files/evidence/{base,head}-probe.log`):

```
BASE  2 scenarios (1 passed, 1 failed)   40 steps (38 passed, 1 skipped, 1 failed)
  ✘ Then Working Capital Loan Transactions tab has a "ACCRUAL" transaction with date "05 September 2028" ...
      The number of journal entries for the transaction does not match the expected count! Expected: 2, Actual: 0
HEAD  2 scenarios (2 passed)             40 steps (40 passed)
```

The stored rows after the run, loan 1 (`files/evidence/*-loans-transactions-balances-journal.txt`):

| | base | head |
| --- | --- | --- |
| `m_wc_loan.loan_status_id` | 700 (OVERPAID) | 700 (OVERPAID) |
| `m_wc_loan_balance` fee / fee_paid / overpayment | 40 / 40 / 60 | 40 / 40 / 60 |
| `m_wc_loan_transaction` | type 1 9000 (1 Sep), type 2 9100 (5 Sep) | the same, plus type 10 (accrual) 40 on 5 Sep |
| GL Interest/Fee Receivable 112603 | no rows | debit 40 |
| GL Fee Income 404007 | no rows | credit 40 |

The request trees (`files/evidence/{base,head}-trees.txt`, from `files/tree.py` on the recordings):

    POST /working-capital-loans/1/charges -> 200
    BASE    WorkingCapitalLoanChargeAccrualService#processOnChargeAdded(charge=...)          144 events

    HEAD    WorkingCapitalLoanChargeAccrualService#processOnChargeAdded(charge=...)
            WorkingCapitalLoanChargeAccrualService#accrueOnClosure(closingDate=2028-09-05)
              WorkingCapitalLoanChargeAccrualService#processClosureAccruals(closingDate=2028-09-05)
                WorkingCapitalLoanTransaction#accrual(amount=40.0, transactionDate=2028-09-05)   226 events

    POST /jobs/WC_LOAN_COB/inline (21 and 22 September, loan 1 OVERPAID) -> 200
    BASE and HEAD   74 events, one m_wc_loan select, no accrual service call: the loan is not in the job's set

Probe 2 is the control that separates "overpaid" from "settled from overpayment": the same loan
shape, overpaid by 30, gets a 40 fee. 30 is settled from the overpayment, 10 stays outstanding,
the loan goes back to `ACTIVE`, and the COB walk to 21 October runs
`processDueDateAccruals(businessDate=2028-10-20) → accrual(amount=40.000000)` on base
(`processChargeAccrualsOnCOB` on head), the `ACCRUAL` row is there on both sides. The difference
between the two probes is only whether the loan is still overpaid after the charge is added.

The same probe with the server started by plain `java -jar`, no agent: base `2 scenarios (1
passed, 1 failed)`, the same message, the same rows (`files/evidence/base-noagent-probe.log`,
`base-noagent-loans-transactions-balances-journal.txt`).

## Intended, confirmed by a recording ✅

- In due-date mode the add itself still posts no accrual (`processOnChargeAdded` returns without
  a transaction on both sides), and the COB sweep accrues an active loan's charge on its due date
  on both sides (probe 2, `accrual(amount=40.000000, transactionDate=2028-10-20)`).
- The repayment that overpays a loan runs the closure path on both sides
  (`accrueOnClosure(closingDate=2028-09-05) → processClosureAccruals`), with nothing to accrue at
  that moment. Head extends the same path to the add of a charge, which is where the gap was.
- Disbursement, repayment, charge settlement from the overpayment, status and balance rows are
  identical on both sides. The only added rows on head are the accrual and its two journal
  entries.

## Unintended 🔴

None. The diff's production call sites are the charge add, the COB business step and the
configuration lookup, and the only trace differences are under `addCharge` and the renamed COB
entry point (`processDueDateAccruals` to `processChargeAccrualsOnCOB`, same call sites, same
dates).

## Seen but not claimed

On both sides the settlement of the fee from the overpayment moves 40 in the balance row but
posts no journal entry: after the head run the ledger shows Other Credit Liability at a 100
credit and Interest/Fee Receivable at a 40 debit while the balance row says 60 overpaid and the
fee paid. Whether the ledger is meant to net those at refund or closure was not established
here, it is the same on base and head and outside the PR's behavior, so it is noted and not
filed.

## Security

Nothing on the path is an authn/authz decision. Both sides authenticate the same way (`mifos`
basic auth, tenant header). Per Fineract's `SECURITY.md` the in-scope surface is the REST API
and its authorization, which this PR does not alter. The defect is an accounting one.

## Coverage and limits

- One product (`WCLP_ACC_DEF_REV_AM`), one charge type (specified due date fee), one accrual
  mode (`charge-accrual-date=due-date`), PostgreSQL only. Submitted-date mode accrues on add on
  both sides and was not probed. The new `wcl-charge-accrual-time=real-time` switch exists on
  head only and was left at its default `EOD`, so the probe touches no head-only configuration.
- The COB job is driven through `POST /jobs/WC_LOAN_COB/inline`, so it is a request recording
  here. Its per-day loop is visible as one `process...Accruals(businessDate=...)` call per day.
- Request recordings do not carry the query string, so recordings are identified by the
  application methods they run (`files/tree.py`).
- Run-to-run stability: both sides were recorded once under the agent, base once more with no
  agent, same pass/fail and rows each time. The probe stands as the gold trace for this path
  (`files/manifest.yaml`).
- The gold-traces engine's `check --record` was not used: Fineract records on a separately
  started server driven by an E2E suite, so record, tree and database reads were run by hand
  (`files/tree.py`, `reproduce.sh`).

## Reproduce

`reproduce.sh` in this directory: PostgreSQL container, boot jar on base, start it under the
agent, real request, probe feature, database rows per loan, request trees, repeat on head.
`AGENT=0 ./reproduce.sh` is the no-agent control. Sanitized recordings of the overpaying
repayment, the charge add, one post-due-date COB on the overpaid loan and the control's COB walk
for both sides are under `files/traces/`.

Copyright 2026 Elizabeth Lawler. CC BY 4.0.
