COMPOSE = docker compose -p flagshipday2ledger
.PHONY: up m1 m2
up:
	$(COMPOSE) up -d --build
m1:
	python3 contract/check_contract.py --local-url http://127.0.0.1:18302
	python3 check_posting.py
	$(COMPOSE) exec -T db psql -U postgres -v ON_ERROR_STOP=1 < db/check_seal.sql
# Import both fixture feeds twice (replay must change nothing), then check the result in SQL.
m2:
	$(COMPOSE) exec -T ledger bin/rails settlement:import
	$(COMPOSE) exec -T ledger bin/rails settlement:import
	$(COMPOSE) exec -T db psql -U postgres -v ON_ERROR_STOP=1 < db/check_feeds.sql

# RSpec against a fresh PostgreSQL. Uses local Ruby 3.3+ and DATABASE_URL when available (CI);
# otherwise builds the app image and runs it against a throwaway database.
.PHONY: test
test:
	@if command -v bundle >/dev/null 2>&1 && ruby -e 'exit(Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.3"))' 2>/dev/null && [ -n "$$DATABASE_URL" ]; then \
	  RAILS_ENV=test bin/rails db:migrate && RAILS_ENV=test bundle exec rspec; \
	else \
	  p=ledgertest$$$$; docker compose -f compose.test.yaml -p $$p run --rm --build test; s=$$?; \
	  docker compose -f compose.test.yaml -p $$p down -v >/dev/null 2>&1; exit $$s; \
	fi
