# quarry: Proxmox guests from Nix data. `make` or `make help` lists the targets.
SHELL := bash
.SHELLFLAGS := -euo pipefail -c
.DELETE_ON_ERROR:
.DEFAULT_GOAL := help
.SUFFIXES:
MAKEFLAGS += --warn-undefined-variables --no-builtin-rules --no-print-directory

# Every build and test runs at low CPU and IO priority, so the desktop stays usable while
# worktrees build. LOWPRIO=0 turns it off (benchmarks).
LOWPRIO ?= 1
ifeq ($(LOWPRIO),1)
$(shell renice -n 19 -p $$PPID >/dev/null 2>&1; ionice -c 3 -p $$PPID >/dev/null 2>&1)
endif
# Use the dev shell when not in it already.
ifeq ($(IN_NIX_SHELL),)
DEV ?= nix develop -c
else
DEV ?=
endif

NIX_FILES = git ls-files -z '*.nix'

.PHONY: help
help: ## Show the targets
	@awk 'BEGIN {FS = ":.*##"} /^##@/ {printf "\n%s\n", substr($$0, 5)} /^[a-z-]+:.*##/ {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

##@ Build
.PHONY: build clean
build: ## Build the packages
	@echo "nothing to build yet: no package until the first CLI (quarry-1.x)"

clean: ## Remove result links
	rm -f result result-*

##@ Quality
.PHONY: fmt fmt-check lint
fmt: ## Format Nix files
	$(NIX_FILES) | xargs -0r $(DEV) nixfmt

fmt-check: ## Check Nix format
	$(NIX_FILES) | xargs -0r $(DEV) nixfmt --check

lint: ## statix and deadnix
	$(DEV) statix check .
	$(NIX_FILES) | xargs -0r $(DEV) deadnix --fail

##@ Tests
.PHONY: test
test: ## Fixture tests, golden files, tofu validate (no cluster)
	$(DEV) tests/run.sh

.PHONY: e2e
e2e: ## End to end on the testbed (dev-02 only: needs 10.77.0.31:8006 and the testbed token)
	tests/e2e/lxc.sh
	tests/e2e/vm.sh

##@ Aggregate
.PHONY: quick check
quick: fmt-check ## No-build checks, seconds

check: quick ## The merge gate
	$(MAKE) -j3 --output-sync=target lint test build
