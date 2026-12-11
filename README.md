# ledger-rails

A double-entry settlement ledger in Rails 8 and PostgreSQL 16. It posts balanced operations through an idempotent API, imports two settlement feeds into a review queue, and closes monthly periods with reports that can be revised but never rewritten.

## The decision

**Balance and immutability are enforced by PostgreSQL, not only by Rails validations.** A deferred constraint trigger checks that every operation's entries sum to zero at commit, and triggers reject any UPDATE or DELETE on posted rows. Corrections are new reversing operations.

- **Rejected alternative:** model validations alone.
- **Why:** validations do not see raw SQL or a second concurrent insert. The test suite posts unbalanced, appended, updated and deleted rows straight through SQL, and PostgreSQL rejects each one.
- **Cost:** the deferred trigger adds work to every commit. That throughput cost has not been measured yet.

## Results (verified December 10, 2026, Docker, Ruby 3.3, PostgreSQL 16)

- **Idempotent posting (M1):** two simultaneous identical POSTs returned 201 and 200 with identical receipts. Shared digest vectors and eight contract scenarios pass.
- **Feed import and review queue (M2):** importing both fixture feeds twice gives 9 records, 2 auto-matched into 1 operation and 7 queued with a reason (3 duplicate, 2 partial settlement, 2 reversal), and 0 unexplained. The replayed import posts nothing new.
- **Close and revise (M3):** October closes as v1 (3 operations). Late reviewer decisions produce v2 (5 operations), which supersedes v1. v1 still re-renders byte-identically, and every changed balance traces to an adjustment and its feed sources.
- **Cross-service recovery:** the [durable Java worker](https://github.com/iamjeshurun/durable-job-worker-java) lost a committed 201, was SIGKILLed and restarted, then recovered by digest lookup. The ledger held exactly one operation with two balancing entries. [Trace](https://github.com/iamjeshurun/durable-job-worker-java/blob/main/reports/day3-recovery.json).
- `make test`: 51 RSpec examples, 0 failures. CI runs the suite and the contract checks on every PR.

Full log of what was verified, and how: [STATUS.md](STATUS.md). Milestones: [SPEC.md](SPEC.md).

## Run it

Needs Docker and Python 3.

```bash
make test   # RSpec against a throwaway PostgreSQL
make up     # start the ledger (port 18302) and PostgreSQL; wait for Puma to listen
make m1     # contract vectors, concurrent POST check, SQL seal checks
make m2     # import both feeds twice and check the result in SQL
make m3     # close 2026-10, apply late decisions, issue v2, verify bytes
```

Start from a fresh volume (`docker compose -p flagshipday2ledger down -v`), because the checks use fixed fixture IDs.

**Review queue page:** with the stack up, run `docker compose -p flagshipday2ledger exec ledger bin/jobs` in a second terminal, open http://localhost:18302/review, upload both files from `fixtures/feeds/`, and refresh once the worker has processed them. This page is a local demo and has no authentication.

## Not done yet

- **M4, closing under concurrent writes:** both cutoff strategies (snapshot and period lock) are built and tested, but the timed seeded comparison (`reports/cutoff.md`) has not been run.
- A counterpart that arrives in a later import is queued as "missing counterpart" and not re-paired.
