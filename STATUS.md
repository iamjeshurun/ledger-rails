# Day 2 · Rails ledger

Verified December 10, 2026 on Ruby 3.3, Rails 8.0 and PostgreSQL 16 in Docker. Three shared digest vectors and eight HTTP scenarios passed. Two simultaneous identical POSTs returned 201 and 200 with identical receipts. PostgreSQL rejected an unbalanced posting at deferred validation and rejected a balanced pair appended to a sealed operation through SQL.

Run make up in a fresh disposable environment, wait for Puma to listen, then make m1. The shared suite starts with an absent fixed fixture UUID. To repeat against the same stored database use a separate fresh test instance. Next integration milestone: lose a real post-commit response, recover through Java digest lookup, and check both stores. Feed import and period close are later milestones.

## Day 3 · Verified with the Java delivery worker

The worker's isolated integration harness ran this Rails implementation against PostgreSQL. In the lost-response drill Rails committed a posting and returned 201 to the fault proxy. The proxy discarded the reply. After a SIGKILL and restart, Java used GET and matched the original digest. SQL checks before restart and after recovery each found one operation and the same two balancing entries. The second drill passed the reply through and interrupted Java before its local completion commit, with the same ledger outcome.

[Recorded trace and receipts](https://github.com/iamjeshurun/durable-job-worker-java/blob/d75f977fa50ea4a231856269a5a347ec089a57e9/reports/day3-recovery.json)

## Day 4 · Conventional Rails 8 API app + RSpec (M1)

The single ledger.rb is now a standard Rails 8 API layout: app/controllers/api/operations_controller.rb, app/models (Operation, Entry, Account, PostingRequest), config/, and bin/rails. The schema lives in db/migrate/20261210000001_create_ledger.rb. It contains the same DDL as the removed db/schema.sql: balance-at-commit trigger, sealing, entry and operation immutability. The container runs `bin/rails db:migrate` before Puma. Validation and digest code moved unchanged into PostingRequest. The API routes, status codes and bodies are the same.

Verified December 10, 2026 (Docker, Ruby 3.3, PostgreSQL 16):
- `make test` → `26 examples, 0 failures`. It covers the digest vectors, the invalid fixtures and extra rejection cases, the eight shared HTTP steps, receipt equality on repeat and lookup, no writes on 422, one 201 + one 200 under concurrency, and raw-SQL rejection of unbalanced, unsealed, appended, updated and deleted rows.
- `make up` and `make m1` on a fresh volume → 3 digest vectors, 8 HTTP steps, concurrent POST check, and check_seal.sql all pass.
- Java `make m3-integration` against e36b2b5 → both recovery drills pass (Java PR task4-ledger-migrations).

Gotcha: a database created by the old initdb schema.sql fails the migration ("relation accounts already exists"). Recreate the stack with `docker compose -p flagshipday2ledger down -v`. The feed import WIP (PR 1) still requires the removed ledger.rb and will be ported in M2. Next: CI.

## Day 4 · CI

GitHub Actions (.github/workflows/ci.yml) has two jobs: **test** (`make test`) and **contract** (the existing Python checks against the Compose stack). First run on PR 3, December 10, 2026: both jobs passed (test 1m03s on a postgres:16 service container; contract 1m23s).

## Day 4 · M2 done: two feeds and a review queue

Built from the WIP draft and aligned with SPEC.md: `feed_records` (UNIQUE feed, external_id) and `matches` (auto | review | rejected, with a reason). Both are append-only in PostgreSQL. The one exception is a queued review row, which a named reviewer can decide exactly once. Exact matches post through `LedgerPosting`, the same write path as the API, using deterministic UUIDv8 operation IDs, so a replayed import cannot double-post. Duplicates, partial settlements, reversals, lone records and field mismatches are queued with a reason. Reviewers can reject a whole reference or one source; a remaining exact pair then posts. They can also approve a reversal, which requires a posted original of the same amount that has not already been reversed. Rake tasks: `settlement:import`, `settlement:queue`, `settlement:review`.

Verified December 10, 2026 (Docker, Ruby 3.3, PostgreSQL 16):
- `make test` → `39 examples, 0 failures` (M1 + 13 M2 examples)
- Fresh `make up`, then `make m1` → all pass. `make m2` → two imports produce the summary in fixtures/feeds/expected.json: 9 records, 2 auto records in 1 operation, 7 queued (duplicate 3, partial settlement 2, reversal 2), 0 unexplained. db/check_feeds.sql confirms this independently in SQL.
- Java `make m3-integration` against 9f10280 → both recovery drills still pass.

Not yet: a review-queue page (only rake and JSON so far), Solid Queue background import, and a counterpart that arrives in a later import (it is queued as "missing counterpart" and not re-paired). Next: M3 close and revise.

## Day 4 · M3 done: close and revise

Migration 3 adds `periods` (open → closing → closed, forward only), `close_reports` (version, supersedes_id, body jsonb, the exact issued bytes in body_text, and body_sha256 computed by trigger) and `close_report_members` (the exact operation membership). Reports and members are append-only. A revision must supersede the previous version of the same period, and body must equal body_text, both enforced in PostgreSQL. `PeriodClose.issue!` takes one REPEATABLE READ snapshot of the operations dated in the period and persists membership and the rendered bytes in the same transaction. Issuing again with unchanged membership is a no-op. Otherwise it writes v(n+1), which lists each added operation as an adjustment with its feed sources ("api" for API postings), the original operation it corrects, and its net per account, plus from/to/delta per changed balance. `close:verify` re-renders every version from its stored membership and compares bytes.

Verified December 10, 2026 (Docker, Ruby 3.3, PostgreSQL 16):
- `make test` → `44 examples, 0 failures` (5 new M3 examples).
- Fresh `make up`, then `make m1 && make m2 && make m3`: all pass.
  - v1 for 2026-10: 3 operations (S-100 and the two m1 API postings), CASH 3750.
  - Late decisions: S-200 reject bank/B03, which posts the remaining pair, and an R-100 reversal approval.
  - v2: 5 operations, CASH 3200. Adjustments are bank/B02 + processor/P02 (+700) and bank/B05 + processor/P04 (−1250, correcting the S-100 operation). The change of −550 equals the adjustment nets.
  - Both versions re-render byte-identically, and db/check_close.sql passes.
  - A second `make m3` is a no-op that still passes.

Not yet: M4 (concurrent writes during close, cutoff strategy comparison). This close uses the snapshot strategy only.

## M4 · closing under concurrent writes: code and seeded scenarios (timed comparison held)

- **Two cutoff strategies in `PeriodClose.issue!(month, strategy:)`:**
  - `:snapshot` (the default, from M3) issues from whatever is committed now. A posting still in flight lands in the next version as a traced adjustment.
  - `:lock` takes the period's advisory lock exclusively before the REPEATABLE READ snapshot. Every posting holds that lock in shared mode until it commits, so the close waits for in-flight postings and holds off new ones.
- **The SPEC interleaving, as RSpec:** hold a low-sequence posting open, commit a higher sequence, issue, then commit the first.
  - Snapshot: v1 has only the higher sequence. v2 adds the low sequence as an adjustment, v1's bytes are unchanged, and 0 operations are unexplained.
  - Lock: the close was still waiting 0.5 s later, then issued a complete v1 (both sequences). No revision was needed, and 0 are unexplained.
- `CutoffScenario` builds a seeded workload (postings, some held open, one close), identical for both strategies.

`make test` → `49 examples, 0 failures`. **Held:** the timed seeded comparison (`make m4 SEED=42` → reports/cutoff.md, with time to close and adjustment counts). It waits until the canary benchmark has finished, so the Mac's timings stay clean.

## Review UI and Solid Queue imports

- `make test` — 51 examples, 0 failures using disposable PostgreSQL.
- The request spec submits real multipart forms with route-specific CSRF tokens, verifies that the import is queued, starts a Solid Queue worker, checks the resulting partial settlement exception, and verifies the persisted reviewer decision. A missing upload enqueues no job.

## M4 · timed cutoff comparison: done (December 11, 2026)

`make m4 SEED=42 RUNS=10` → reports/cutoff.md and reports/cutoff.json. Each run replays CutoffScenario(42 + i): 40 postings over about 2 s, 6 of them held open for 200–800 ms, and a close at 1 s. Both strategies replay identical plans, each in a fresh period, on a throwaway PostgreSQL 16.

| strategy | close s (median / max) | worst writer stall s (median / max) | ops in v1 | adjustments | unexplained |
|---|---|---|---:|---:|---:|
| snapshot | 0.089 / 1.455 | 0.068 / 2.052 | 165 | 235 | 0 |
| lock | 0.533 / 0.813 | 0.478 / 0.838 | 196 | 204 | 0 |

Reading:
- **Lock** waits for in-flight postings: its typical close is about 6× slower and it stalls writers about half a second. In exchange, v1 captures 31 more operations across the 10 runs, so fewer adjustments are needed.
- **Snapshot** closes immediately and pushes the in-flight postings into the revision.
- Both had 0 unexplained differences, and v1 bytes were unchanged in every run.
- Snapshot's worst case (1.46 s close, 2.05 s stall) is an outlier I have not explained yet; neither strategy takes the other's lock. It needs a repeat with per-step timing before it is claimed.

The load average inside the Docker VM was 1.6–1.7. The Mac host was at 9–15 from other containers, so the timings are illustrative.
