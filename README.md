# Day 2 · Rails ledger

Verified December 10, 2026 on Ruby 3.3, Rails 8.0 and PostgreSQL 16 in Docker. Three shared digest vectors and eight HTTP scenarios passed. Two simultaneous identical POSTs returned 201 and 200 with identical receipts. PostgreSQL rejected an unbalanced posting at deferred validation and rejected a balanced pair appended to a sealed operation through SQL.

Run make up in a fresh disposable environment, wait for Puma to listen, then make m1. The shared suite starts with an absent fixed fixture UUID. To repeat against the same stored database use a separate fresh test instance. Next integration milestone: lose a real post-commit response, recover through Java digest lookup, and check both stores. Feed import and period close are later milestones.

## Review settlement imports

Run `make up` and in another terminal run `docker compose -p flagshipday2ledger exec ledger bin/jobs`. Open `http://localhost:18302/review`, upload both fixture feeds and refresh after the queue worker processes them. Reviewers can reject an entire exception or a selected source, and approve eligible reversals. The name field records a supplied audit label. This review surface is for the local demo and requires authentication before use by a shared team.
