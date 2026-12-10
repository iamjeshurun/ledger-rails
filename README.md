# Day 2 · Rails ledger

Verified December 10, 2026 on Ruby 3.3, Rails 8.0 and PostgreSQL 16 in Docker. Three shared digest vectors and eight HTTP scenarios passed. Two simultaneous identical POSTs returned 201 and 200 with identical receipts. PostgreSQL rejected an unbalanced posting at deferred validation and rejected a balanced pair appended to a sealed operation through SQL.

Run make up in a fresh disposable environment, wait for Puma to listen, then make m1. The shared suite starts with an absent fixed fixture UUID. To repeat against the same stored database use a separate fresh test instance. Next integration milestone: lose a real post-commit response, recover through Java digest lookup, and check both stores. Feed import and period close are later milestones.
