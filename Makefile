.PHONY: check test lint format

check: lint test

test:
	busted

lint:
	luacheck .
	stylua --check .

format:
	stylua .
