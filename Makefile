.PHONY: verify lint test

verify: lint test

lint:
	bash -n scripts/agenthub-skill-source.sh

test:
	bash tests/acceptance.sh
