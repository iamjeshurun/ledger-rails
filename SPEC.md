# Ledger: reconciliation and period close (Rails, new) — target résumés: Finance/BI (lead), SWE, Cloud (DR drill later)

## One-line pitch
A Rails ledger that imports two settlement feeds, posts balanced double-entry operations, reconciles them, and closes periods with auditable revisions.

## Stack (fixed, no substitutions)
Ruby 3.3+, Rails 8, PostgreSQL 16, Active Job on Solid Queue, RSpec, Docker Compose.

## Data model
- `accounts(id, code UNIQUE, kind)`
- `operations(id, operation_id uuid UNIQUE, source, request_digest, status, ledger_seq bigserial, created_at)`
- `entries(id, operation_id FK, account_id FK, amount_cents bigint, direction)`
  - Deferred constraint trigger: signed entries of each operation sum to 0 at commit.
  - Trigger rejects UPDATE/DELETE on entries. Corrections are new reversing operations.
- `feed_records(id, feed, external_id, amount_cents, value_date, raw jsonb)`, UNIQUE(feed, external_id)
- `matches(feed_record_id, operation_id, status: auto|review|rejected, reason)`
- `periods(id, starts_on, ends_on, status: open|closing|closed)`
- `close_reports(id, period_id, version, issued_at, body jsonb, supersedes_id)` — issued rows are immutable.

## Shared ledger contract

Implement the [normative contract](contract/CONTRACT.md) and run its [shared fixtures](contract/fixtures/operations.json). Rails owns posting and closing. Java interacts only through the API. Store the effective date, currency and request digest, and seal each posted operation atomically. Reject empty postings, unbalanced amounts and later inserts into posted operations, including balanced pairs.

## Milestones
- **M1: posting enforced by the database.** Unbalanced operations are rejected at commit, a duplicate `operation_id` returns the original, posted entries cannot change, and the API contract above holds.
  Done when: `make m1` passes.
- **M2: two feeds and a review queue.** Import `fixtures/feeds/bank.csv` and `fixtures/feeds/processor.json`. Exact matches post automatically. Duplicates, reversals and partial settlements go to the review queue with a reason.
  Done when: `make m2` passes, with the fixture's expected auto/review counts and 0 unexplained records.
- **M3: close and revise.** Close a period and issue report v1. A late correction issues v2, which supersedes v1; v1 stays byte-identical, and every changed figure traces to a source event.
  Done when: `make m3` passes.
- **M4 (L3): closing under concurrent writes.** Run a seeded workload of imports and approvals that overlap the close. Compare (a) lock-the-period-then-close against (b) persisting the exact visible operation membership in the issuing transaction, with late arrivals posted as next-period adjustments. Report unexplained differences (must be 0), time to close, and number of adjustments. Hold a low-sequence transaction open, commit a higher sequence, issue v1, then commit the first. Persist membership and original issued bytes so v1 is reproducible; allocate late adjustments by explicit effective-date policy. Exercise concurrent identical POSTs and raw-SQL mutations.
  Done when: `make m4 SEED=42` writes `reports/cutoff.md`.

## Out of scope
Fuzzy or ML matching, ISO 20022 parsing (later upgrade), any UI beyond a plain review-queue page.

## Interview story
- **Decision:** enforce balance and immutability in PostgreSQL, not only in Rails validations.
- **Alternative rejected:** model validations alone.
- **Failure that changed my mind:** a raw-SQL or concurrent insert that validations miss; show the test.
- **Where it breaks:** the deferred trigger costs throughput; measure how much.
