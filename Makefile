.PHONY: verify lint test verify-docker

verify: lint test

lint:
	bash -n scripts/agenthub-skill-source.sh

test:
	bash tests/acceptance.sh

verify-docker:
	bash tests/docker-smoke.sh
