.PHONY: test check

test:
	nvim --clean --headless --cmd "set rtp+=." -l tests/run.lua

check:
	uv run scripts/check.py
