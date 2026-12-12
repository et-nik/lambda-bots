# Shortcuts for the commands of README.md and docs/: `make help` lists them. The work stays in scripts/ and cargo;
# kept to what the GNU Make 3.81 of macOS understands.

.DEFAULT_GOAL := help

ifeq ($(shell uname),Darwin)
LB_STAND ?= $(HOME)/Git/half-life/xash3d-fwgs-apple-arm64
STAND_RUN := scripts/stand/macos-run.sh
PACKAGE_TARGETS := macos linux-i386
else
LB_STAND ?= /opt/hlds
STAND_RUN := scripts/stand/linux-run.sh
PACKAGE_TARGETS := linux-i386
endif
# The stand scripts read it from the environment.
export LB_STAND

GAME ?= $(LB_STAND)/valve
MAP ?= crossfire
BOTS ?= 8
CMD ?= lb status
EDITOR_PORT ?= 8090
# bridge.py's own default is the editor's 8090: another one here, so both run side by side.
OBSERVER_PORT ?= 8091
ARGS ?=

EDITOR_DIR := tools/editor
EDITOR_MODULES := $(EDITOR_DIR)/node_modules/.package-lock.json
EDITOR_PAGE := $(EDITOR_DIR)/dist/index.html
EDITOR_SOURCES := $(shell find $(EDITOR_DIR)/src -type f) \
    $(addprefix $(EDITOR_DIR)/,index.html package.json tsconfig.json vite.config.ts)
EDITOR_BIN := build/editor/host/lb-editor

.PHONY: help build build-debug build-linux package cli \
    check fmt lint test test-maps abi \
    editor editor-dev editor-build editor-build-linux observer observer-demo fake-llm \
    stand-install stand-run stand-cmd stand-log stand-stop

help: ## This list
	@if [ -t 1 ]; then bold=$$(printf '\033[1m'); cyan=$$(printf '\033[36m'); off=$$(printf '\033[0m'); fi; \
	awk -v bold="$$bold" -v cyan="$$cyan" -v off="$$off" 'BEGIN { FS = ":.*## " } \
	    /^##@ / { printf "\n%s%s%s\n", bold, substr($$0, 5), off; next } \
	    /^[a-z][a-z0-9-]*:.*## / { printf "  %s%-19s%s %s\n", cyan, $$1, off, $$2 }' $(MAKEFILE_LIST); \
	printf '\n%sVariables%s (make <target> NAME=value)\n' "$$bold" "$$off"; \
	printf '  %-19s %s\n' \
	    LB_STAND "the test stand, also from the environment: $(LB_STAND)" \
	    GAME "the mod directory the editor, the observer and test-maps read: $(GAME)" \
	    "MAP, BOTS" "what stand-run starts: $(MAP), $(BOTS)" \
	    EDITOR_PORT "$(EDITOR_PORT)" \
	    OBSERVER_PORT "$(OBSERVER_PORT)" \
	    ARGS "more arguments for the command a target runs"

##@ Build

build: ## The module for this machine, release, checked (build/release-*)
	scripts/build.sh

build-debug: ## The macOS debug module (build/dev-macos)
	scripts/build.sh macos --debug

build-linux: ## The Linux i386 module in Docker; ARGS=--test runs the i686 tests too
	scripts/build-linux-i386-docker.sh $(ARGS)

package: ## Build the modules and pack them into dist/: make package VERSION=0.1.0-m6
	@test -n "$(VERSION)" || { echo "usage: make package VERSION=<version>" >&2; exit 2; }
	scripts/build.sh $(PACKAGE_TARGETS) --package "$(VERSION)"

cli: ## lb-cli: make cli ARGS="config check data/"
	cargo run --release -p lb-cli -- $(ARGS)

##@ Checks

check: ## Everything CI's lint-test job runs
	cargo fmt --all --check
	cargo clippy --workspace --all-targets -- -D warnings
	cargo test --workspace
	cargo xtask abi --check
	cargo xtask layering
	cargo run -p lb-cli -- config check data/
	cargo deny check bans licenses sources

fmt: ## Format the Rust code
	cargo fmt --all

lint: ## clippy, warnings as errors
	cargo clippy --workspace --all-targets -- -D warnings

test: ## The workspace's tests: make test ARGS="-p lb-nav"
	cargo test $(if $(ARGS),$(ARGS),--workspace)

test-maps: ## The obstacle courses, on the maps of GAME
	LB_MAPS_DIR="$(GAME)/maps" cargo test --release -p lb-testkit $(ARGS)

abi: ## Write the C headers of the ABI again (adapter/include/lb)
	cargo xtask abi

##@ Web tools

editor: editor-build ## Build the map editor and run it on GAME: open the link it prints
	$(EDITOR_BIN) --game "$(GAME)" --listen 127.0.0.1:$(EDITOR_PORT) $(ARGS)

# lb-editor runs in the background and stops with vite, however vite ends.
editor-dev: $(EDITOR_MODULES) ## The editor's page from vite, reloaded as it changes, over lb-editor's API
	cargo build --release -p lb-editor
	@echo "open lb-editor's link first (it sets the cookie), then vite's"
	@target/release/lb-editor --game "$(GAME)" --listen 127.0.0.1:$(EDITOR_PORT) $(ARGS) & pid=$$!; \
	    trap 'kill $$pid 2>/dev/null' EXIT INT TERM; \
	    cd $(EDITOR_DIR) && LB_EDITOR_URL=http://127.0.0.1:$(EDITOR_PORT) npm run dev

editor-build: $(EDITOR_PAGE) ## lb-editor with its page built in (build/editor/host)
	scripts/build-editor.sh --no-page

editor-build-linux: $(EDITOR_PAGE) ## The same as a static Linux x86_64 binary, for a server
	scripts/build-editor.sh --linux --no-page

$(EDITOR_MODULES): $(EDITOR_DIR)/package-lock.json
	cd $(EDITOR_DIR) && npm ci --no-audit --no-fund
	@touch $@

$(EDITOR_PAGE): $(EDITOR_MODULES) $(EDITOR_SOURCES)
	cd $(EDITOR_DIR) && npm run build

observer: ## The observer of a running server; the secret comes from LB_TELEMETRY_SECRET
	cd tools/observer && python3 bridge.py --http-port $(OBSERVER_PORT) --maps-dir "$(GAME)/maps" $(ARGS)

observer-demo: ## The observer on made-up telemetry, without a server
	@cd tools/observer && { python3 fake_server.py --secret test & pid=$$!; \
	    trap 'kill $$pid 2>/dev/null' EXIT INT TERM; \
	    LB_TELEMETRY_SECRET=test python3 bridge.py --http-port $(OBSERVER_PORT) $(ARGS); }

fake-llm: ## A stand-in chat model on 127.0.0.1:8099 (tools/chat/fake_llm.py)
	python3 tools/chat/fake_llm.py $(ARGS)

##@ Test stand

stand-install: ## Build the module and install it into the macOS stand; ARGS="--disable-yapb --link-config"
	scripts/stand/macos-install.sh $(ARGS)

stand-run: ## Start the stand's server in the background: MAP, BOTS, ARGS='--set "sv_cheats 1"'
	$(STAND_RUN) --map $(MAP) --bots $(BOTS) --dev --interactive $(ARGS)

stand-cmd: ## A command to the server's console: make stand-cmd CMD="lb list"
	scripts/stand/lbcmd.sh "$(CMD)"

stand-log: ## Follow the server's console
	tail -f stand-runs/current/console.log

stand-stop: ## Stop the server
	scripts/stand/lbcmd.sh --stop
