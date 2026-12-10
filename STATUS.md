# Day 2 · Rails ledger

Verified December 10, 2026 on Ruby 3.3, Rails 8.0 and PostgreSQL 16 in Docker. Three shared digest vectors and eight HTTP scenarios passed. Two simultaneous identical POSTs returned 201 and 200 with identical receipts. PostgreSQL rejected an unbalanced posting at deferred validation and rejected a balanced pair appended to a sealed operation through SQL.

Run make up in a fresh disposable environment, wait for Puma to listen, then make m1. The shared suite starts with an absent fixed fixture UUID. To repeat against the same stored database use a separate fresh test instance. Next integration milestone: lose a real post-commit response, recover through Java digest lookup, and check both stores. Feed import and period close are later milestones.

## Day 3 · Verified with the Java delivery worker

The worker's isolated integration harness ran this Rails implementation against PostgreSQL. In the lost-response drill Rails committed a posting and returned 201 to the fault proxy. The proxy discarded the reply. After a SIGKILL and restart, Java used GET and matched the original digest. SQL checks before restart and after recovery each found one operation and the same two balancing entries. The second drill passed the reply through and interrupted Java before its local completion commit, with the same ledger outcome.

[Recorded trace and receipts](https://github.com/iamjeshurun/durable-job-worker-java/blob/d75f977fa50ea4a231856269a5a347ec089a57e9/reports/day3-recovery.json)
