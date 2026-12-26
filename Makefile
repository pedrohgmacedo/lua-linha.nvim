.PHONY: test

test:
	nvim --clean --headless --cmd "set rtp+=." -l tests/run.lua
