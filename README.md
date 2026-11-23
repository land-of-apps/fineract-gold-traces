# fineract gold trace examples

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
