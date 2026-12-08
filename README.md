# fineract gold trace examples

<!-- cover:start -->
## The issues in this repository

Each issue has its own folder with its own README and `reproduce.sh`. Pick one, open its folder, and follow "Reproduce it". The pictures are drawn from the recordings in that folder.

### [Fineract: a charged-off loan took a new discount fee, grew its receivable and could not be un-charged-off](controls/fineract-charged-off-loan-accepts-discount-fee/)

Apache Fineract is a core banking platform. A charged-off working-capital loan has already been written to expense in full. On BASE, such a loan still accepted a new discount fee: its receivable and a deferred-revenue liability grew on a loan the bank had already written off, and the charge-off could no longer be undone. PR 6431 (FINERACT-2455) refuses the fee. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-charged-off-loan-accepts-discount-fee/diagrams/issue-flow.svg)](controls/fineract-charged-off-loan-accepts-discount-fee/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `4b95e9d5f`): the discount fee on the charged-off loan is accepted: the loan row is updated and two journal entries are written.

![sequence-base](controls/fineract-charged-off-loan-accepts-discount-fee/diagrams/sequence-base.png)

**After** (HEAD `1bb89089e`): `makeDiscountFee` refuses the fee with `GeneralPlatformDomainRuleException`; nothing is posted and the command is recorded as failed.

![sequence-head](controls/fineract-charged-off-loan-accepts-discount-fee/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-charged-off-loan-accepts-discount-fee/](controls/fineract-charged-off-loan-accepts-discount-fee/) (see its README).

### [Fineract: a discount fee adjusted below its realized income, then charged off or written off, keeps the excess income](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/)

In Apache Fineract a working-capital loan's discount fee is booked as deferred revenue and released to income as the borrower repays. If the fee is then adjusted down below the income already released, and the loan is charged off or written off before the nightly close-of-business job, BASE never takes the excess income back: income stays overstated and the liability goes negative. PR 6434 (FINERACT-2455) makes the final settlement correct it. **Data integrity, money, SQL.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/diagrams/issue-flow.svg)](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `cb6195f61`): the charge-off runs the final amortization, which finds nothing to add and returns without correcting the excess income.

![sequence-base](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/diagrams/sequence-base.png)

**After** (HEAD `6689f02bc`): the final amortization books an adjustment that reverses the excess income and posts its journal entries.

![sequence-head](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction/) (see its README).

### [Fineract: a fee added to an overpaid working-capital loan is collected and never accrued](controls/fineract-fee-added-to-overpaid-loan-never-accrued/)

In Apache Fineract, when a borrower has overpaid a working-capital loan, a fee added afterwards is paid straight out of the overpayment. With accruals recorded on due dates, BASE never books that fee as earned income, because the nightly job skips overpaid loans. The fee is collected but never shows up as accrued fee income. PR 6332 accrues it when it is added. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-fee-added-to-overpaid-loan-never-accrued/diagrams/issue-flow.svg)](controls/fineract-fee-added-to-overpaid-loan-never-accrued/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `f5ff16756`): the fee is stored and paid from the overpayment; `processOnChargeAdded` writes no accrual.

![sequence-base](controls/fineract-fee-added-to-overpaid-loan-never-accrued/diagrams/sequence-base.png)

**After** (HEAD `02b49e20f`): adding the fee to an overpaid loan also runs the closure accruals, so the fee is accrued.

![sequence-head](controls/fineract-fee-added-to-overpaid-loan-never-accrued/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-fee-added-to-overpaid-loan-never-accrued/](controls/fineract-fee-added-to-overpaid-loan-never-accrued/) (see its README).

### [Fineract: A charged-off loan owed 505.54 in its summary and 455.54 in its ledger](controls/fineract-negative-balance-charge-off/)

Apache Fineract keeps a loan's summary row (what every report and statement reads) in step with its transaction ledger. On BASE, when a second tranche was disbursed and the loan charged off the same day, the charge-off left out that morning's down-payment installment. The summary then said the loan owed 505.54 while its own ledger said 455.54, and the general ledger wrote off a different principal again. PR 6444 keeps that installment. **Data integrity, money, SQL.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-negative-balance-charge-off/diagrams/issue-flow.svg)](controls/fineract-negative-balance-charge-off/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `d8e9014df`): the charge-off asks for the installments up to the transaction date and gets 3, missing that day's down-payment installment; the summary is rebuilt from them.

![sequence-base](controls/fineract-negative-balance-charge-off/diagrams/sequence-base.png)

**After** (HEAD `fc04c6095`): the same call returns all 4 installments, so the summary agrees with the ledger.

![sequence-head](controls/fineract-negative-balance-charge-off/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-negative-balance-charge-off/](controls/fineract-negative-balance-charge-off/) (see its README).

### [Fineract: a re-aged loan reports all of its future fixed interest as accrued on day one](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/)

Apache Fineract's loan summary shows how much interest has built up but is not yet due. For a re-aged loan with fixed interest, BASE put the whole fixed interest of every future installment into that figure from the day of the re-age, instead of only the part that had elapsed. PR 6417 scales each period's fixed interest by the days elapsed. **Data integrity, money, web requests.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/diagrams/issue-flow.svg)](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `02b49e20f`): the summary sums each future period's fixed interest whole.

![sequence-base](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/diagrams/sequence-base.png)

**After** (HEAD `4b95e9d5f`): `calculateFixedInterestTillDate` scales each period's fixed interest by the days elapsed.

![sequence-head](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one/) (see its README).

### [Fineract: a written-off loan left 990.39 of its discount fee sitting in a liability account](controls/fineract-write-off-keeps-deferred-discount-fee/)

In Apache Fineract a working-capital loan's discount fee sits in a deferred-revenue liability until it is earned. On BASE, writing the loan off left the unearned part of the fee (990.39 in the recording) in that liability for a loan that was closed, booked the gross principal as loss instead of the net, and the summary still reported unrealized income. PR 6428 settles the fee at write-off. **Data integrity, money, SQL, web requests.** Control case: the defect is on BASE and HEAD fixes it.

[![What goes wrong](controls/fineract-write-off-keeps-deferred-discount-fee/diagrams/issue-flow.svg)](controls/fineract-write-off-keeps-deferred-discount-fee/)

<details><summary>Show the before and after traces</summary>

**Before** (BASE `1bb89089e`): the write-off posts its journal entries and stops; the deferred discount fee is not touched.

![sequence-base](controls/fineract-write-off-keeps-deferred-discount-fee/diagrams/sequence-base.png)

**After** (HEAD `3597c668f`): the write-off runs the final discount-fee amortization, which books the remaining fee and its journal entries.

![sequence-head](controls/fineract-write-off-keeps-deferred-discount-fee/diagrams/sequence-head.png)

</details>

Reproduce: [controls/fineract-write-off-keeps-deferred-discount-fee/](controls/fineract-write-off-keeps-deferred-discount-fee/) (see its README).
<!-- cover:end -->

AppMap gold trace review cases for fineract: each case folder holds the setup files Devin wrote (appmap.yml, the gold trace manifest, focused tests, setup scripts), the recordings, the review, and a `reproduce.sh` that rebuilds it.

How every case is built is in [PROTOCOL.md](PROTOCOL.md). Folder layout is the same as the original `evlawler/goldtrace-examples` repository, so relative paths in the scripts still work.

## Cases

- [`controls/fineract-charged-off-loan-accepts-discount-fee`](controls/fineract-charged-off-loan-accepts-discount-fee) — from `main`
- [`controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction`](controls/fineract-discount-fee-adjustment-then-charge-off-strands-income-correction) — from `main`
- [`controls/fineract-fee-added-to-overpaid-loan-never-accrued`](controls/fineract-fee-added-to-overpaid-loan-never-accrued) — from `main`
- [`controls/fineract-negative-balance-charge-off`](controls/fineract-negative-balance-charge-off) — from `main`
- [`controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one`](controls/fineract-reaged-loan-reports-all-future-fixed-interest-on-day-one) — from `main`
- [`controls/fineract-write-off-keeps-deferred-discount-fee`](controls/fineract-write-off-keeps-deferred-discount-fee) — from `main`

Copied from `evlawler/goldtrace-examples` on 2026-11-23. That repository is unchanged and still holds the full history and Devin's original branches.
