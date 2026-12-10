COMPOSE = docker compose -p flagshipday2ledger
.PHONY: up m1
up:
	$(COMPOSE) up -d --build
m1:
	python3 contract/check_contract.py --local-url http://127.0.0.1:18302
	python3 check_posting.py
	$(COMPOSE) exec -T db psql -U postgres -v ON_ERROR_STOP=1 < db/check_seal.sql
