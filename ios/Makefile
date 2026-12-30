# Tasks for the iOS app; see AGENTS.md. `make help` lists them from the `##`
# notes: a task's note follows its name, then `| ` and the variables it takes;
# a variable's note is a line of its own.

## DEVICE    The simulator, by name (default iPhone 18 Pro; iPhone Duo for fold and unfold)
## RUNTIME   Its runtime, by the start of its name (default iOS 27.2)
## UDID      One simulator exactly, in place of DEVICE and RUNTIME
## TV_DEVICE   The Apple TV simulator (default Apple TV 4K (4th generation))
## TV_RUNTIME  Its runtime (default the newest tvOS 27)
## TV_UDID     One Apple TV simulator exactly, in place of those
## API       The worker run talks to (default https://satvis.space)
## SHOTS     Space-separated shots to capture or caption, e.g. 2Sky
## PLATFORM  ios or macos: the screenshots and listing tasks do that platform alone (default both)
## BASE_URL  The site screenshots opens its views on (default https://satvis.space)
## DRY_RUN   The uploads say what they would change, and change nothing
## VERSION   Listing version (downloads default to draft then live, other tasks to MARKETING_VERSION)
## IOS_VERSION    Override VERSION for iOS
## MACOS_VERSION  Override VERSION for macOS
## BASE      The commit compare holds the working tree to (default its merge base with main)
## WAIT      Seconds compare lets each view load before shooting it (default 45)
## ASC_*     asc's own settings for the uploads and downloads, e.g. ASC_PROFILE, ASC_READ_ONLY=1

DEVICE ?= iPhone 18 Pro
RUNTIME ?= iOS 27.2
TV_DEVICE ?= Apple TV 4K (4th generation)
TV_RUNTIME ?= tvOS 27
API ?=
# Keep Store commands on Satvis even if an environment or command-line setting differs.
override ASC_APP_ID := 1441084766
export ASC_APP_ID

UDID = $(or $(shell scripts/simulator-udid.sh "$(DEVICE)" "$(RUNTIME)"),$(error No available simulator named "$(DEVICE)" $(RUNTIME)))
TV_UDID = $(or $(shell scripts/simulator-udid.sh "$(TV_DEVICE)" "$(TV_RUNTIME)"),$(error No available simulator named "$(TV_DEVICE)" $(TV_RUNTIME)))
DERIVED_DATA = build/DerivedData
APP = $(DERIVED_DATA)/Build/Products/Debug-iphonesimulator/satvis.app
XCODEBUILD = xcodebuild -project satvis.xcodeproj -scheme satvis -derivedDataPath $(DERIVED_DATA) CODE_SIGNING_ALLOWED=NO
TV_APP = $(DERIVED_DATA)/Build/Products/Debug-appletvsimulator/satvisTV.app
TV_XCODEBUILD = $(subst -scheme satvis,-scheme satvisTV,$(XCODEBUILD))
# Unsigned, so it runs outside the sandbox and keeps its files in the user's own Library.
MAC_APP = $(DERIVED_DATA)/Build/Products/Debug/Satvis.app
SOURCES = satvis satvisUITests satvisTV satvisTVUITests SatvisKit scripts/tv-icon.swift

.DEFAULT_GOAL := help

##@ Development
.PHONY: help build run logs format lint clean check

help: ## List the tasks and the variables they take
	@echo "Usage: make <task> [VARIABLE=value ...]"
	@awk -F ':.*## | \\| ' '/^##@ / { print "\n" substr($$0, 5) ":" } \
		/^[a-z-]+:.*## / { line = sprintf("  %-21s %-44s %s", $$1, $$2, $$3); sub(/ +$$/, "", line); print line }' $(MAKEFILE_LIST)
	@echo
	@echo Variables:
	@awk '/^## / { name = $$2; $$1 = $$2 = ""; sub(/^ +/, ""); printf "  %-21s %s\n", name, $$0 }' $(MAKEFILE_LIST)

build: ## Build the app for the simulator | DEVICE RUNTIME UDID
	$(XCODEBUILD) -destination id=$(UDID) build

run: export SIMCTL_CHILD_SATVIS_API = $(API)
run: build ## Build and launch the app on the simulator | DEVICE RUNTIME UDID API
	xcrun simctl boot $(UDID) 2>/dev/null || true
	xcrun simctl install $(UDID) $(APP)
	xcrun simctl launch --terminate-running-process $(UDID) org.frcy.app.satvis

logs: ## Stream the app's log from the simulator | DEVICE RUNTIME UDID
	xcrun simctl spawn $(UDID) log stream --level debug --style compact --predicate 'subsystem == "org.frcy.app.satvis"'

format: ## Format the Swift sources
	swift format -i -r $(SOURCES)

lint: ## Check Swift formatting
	swift format lint -r -s $(SOURCES)

clean: ## Remove only build caches
	rm -rf build/DerivedData build/ci build/compare/base-data SatvisKit/.build

check: lint test-kit ## Run CI checks and compile the UI tests
	scripts/test-listing.sh
	scripts/test-screenshots.sh
	cd .. && pnpm update-parity-fixtures --check
	$(XCODEBUILD) -destination 'generic/platform=iOS Simulator' build-for-testing
	$(XCODEBUILD) -destination 'generic/platform=macOS' build
	$(TV_XCODEBUILD) -destination 'generic/platform=tvOS Simulator' build-for-testing

##@ Testing
.PHONY: test test-kit test-ios test-tv

test: test-kit ## Run the package tests, then the UI tests | DEVICE RUNTIME UDID
	$(MAKE) test-ios

test-kit: ## Run the package tests on macOS
	swift test --package-path SatvisKit

test-ios: ## Run the UI tests on the simulator | DEVICE RUNTIME UDID
	$(XCODEBUILD) -destination id=$(UDID) test

test-tv: ## Run the Apple TV app's UI tests on the simulator | TV_DEVICE TV_RUNTIME TV_UDID
	$(TV_XCODEBUILD) -destination id=$(TV_UDID) test

##@ App Store
.PHONY: screenshots screenshots-caption listing-check metadata-download metadata-upload screenshots-download screenshots-upload release-check

screenshots: ## Capture and caption App Store screenshots | SHOTS BASE_URL PLATFORM
	scripts/screenshots.sh $(SHOTS)

screenshots-caption: ## Rebuild captions from saved raw screenshots | SHOTS PLATFORM
	scripts/screenshots.sh --caption $(SHOTS)

listing-check: ## Check text and captioned screenshots offline | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-upload.sh --validate
	scripts/screenshots-upload.sh --validate

metadata-download: ## Download the listing's text to metadata/ | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-download.sh

metadata-upload: ## Update the listing's text from metadata/ | DRY_RUN PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-upload.sh

screenshots-download: ## Download a version's screenshots | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/screenshots-download.sh

screenshots-upload: ## Replace the selected versions' screenshots | DRY_RUN PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/screenshots-upload.sh

release-check: ## Check Store readiness and URLs read-only | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/release-check.sh

##@ Satvis
.PHONY: build-mac run-mac build-tv run-tv compare fold unfold

build-mac: ## Build the Mac app
	$(XCODEBUILD) -destination platform=macOS build

run-mac: build-mac ## Build and open the Mac app | API
	open -n $(if $(API),--env SATVIS_API=$(API)) $(MAC_APP)

build-tv: ## Build the Apple TV app for the simulator | TV_DEVICE TV_RUNTIME TV_UDID
	$(TV_XCODEBUILD) -destination id=$(TV_UDID) build

run-tv: export SIMCTL_CHILD_SATVIS_API = $(API)
run-tv: build-tv ## Build and launch the Apple TV app on the simulator | TV_DEVICE TV_RUNTIME TV_UDID API
	xcrun simctl boot $(TV_UDID) 2>/dev/null || true
	xcrun simctl install $(TV_UDID) $(TV_APP)
	# Ended first: ended as it is launched again, tvOS goes Home and leaves it behind.
	xcrun simctl terminate $(TV_UDID) org.frcy.app.satvis 2>/dev/null && sleep 1 || true
	xcrun simctl launch $(TV_UDID) org.frcy.app.satvis

compare: build ## Compare the globe's pixels with BASE's | BASE WAIT DEVICE RUNTIME UDID
	scripts/compare.sh $(UDID) $(BASE)

fold: ## Close an iPhone Duo simulator | DEVICE RUNTIME UDID
unfold: ## Open an iPhone Duo simulator | DEVICE RUNTIME UDID
fold unfold: DEVICE = iPhone Duo
fold unfold:
	xcrun simctl boot $(UDID) 2>/dev/null || true
	xcrun simctl bootstatus $(UDID) >/dev/null
	swift scripts/hinge.swift $(UDID) $(if $(filter fold,$@),closed,open)
