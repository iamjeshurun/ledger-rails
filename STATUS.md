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
