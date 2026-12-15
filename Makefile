.DEFAULT_GOAL := help
export PATH := $(PATH):$(HOME)/.local/bin:/opt/homebrew/bin
BUCK := mise exec -- .build/buck2
REINDEER := github:facebookincubator/reindeer[asset_pattern=reindeer-aarch64-apple-darwin.zst,bin=reindeer]@v2026.12.07.00
VARIANT ?= production
SIM ?= iPhone 18 Pro
NOTE ?= Written from the command line
APP := //apps:$(VARIANT)_ios
.PHONY: help setup catalog build ios macos cli test deps rust-deps
help:
	@printf '%s\n' \
		'make ios        Launch the notes app on the iPhone 18 Pro simulator' \
		'make macos      Launch the Mac app' \
		'make cli        Run the command-line client' \
		'make build      Build the simulator app with Buck2' \
		'make test       Run the Rust wrapper, wiring and bundle checks' \
		'make deps       List the features linked into the app' \
		'make rust-deps  Regenerate Buck targets for Rust dependencies' \
		'Use VARIANT=preview for in-memory storage with sample notes'
setup: catalog
catalog: .build/apple/ready
	@python3 build_defs/catalog.py
.build/apple/ready: .build/buck2 build_defs/prelude.sh
	bash build_defs/prelude.sh
.build/buck2:
	bash build_defs/bootstrap.sh
build: catalog
	$(BUCK) build $(APP) --show-output
ios: catalog
	@bundle=$$($(BUCK) build $(APP) --show-simple-output) && \
	sim=$$(bash build_defs/simulator.sh "$(SIM)") && \
	xcrun simctl install "$$sim" "$$bundle" && \
	xcrun simctl launch --terminate-running-process "$$sim" dev.example.notes
macos: catalog
	@bundle=$$($(BUCK) build -c notes.sdk=macosx //apps:$(VARIANT)_macos --show-simple-output) && \
	open -n "$$bundle"
cli: catalog
	$(BUCK) run -c notes.sdk=macosx //apps:cli_demo -- "$(NOTE)"
test: catalog
	mise exec -- bash tests/check.sh
deps: catalog
	$(BUCK) cquery 'filter("^root//features/", deps(//apps:$(VARIANT)_app))'
rust-deps:
	mise exec '$(REINDEER)' -- reindeer -c third_party/rust/reindeer.toml buckify
	python3 build_defs/rust_deps.py
