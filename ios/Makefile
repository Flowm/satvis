# Tasks for the iOS app; see AGENTS.md. `make help` lists them from the `##`
# notes: a task's note follows its name, then `| ` and the variables it takes;
# a variable's note is a line of its own.

## DEVICE    The simulator, by name (default iPhone 18 Pro; iPhone Duo for fold and unfold)
## RUNTIME   Its runtime, by the start of its name (default iOS 27.2)
## UDID      One simulator exactly, in place of DEVICE and RUNTIME
## API       The worker run talks to (default https://satvis.space)
## SHOTS     The screenshots to retake alone, e.g. 2Sky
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
API ?=
# Not ?=, so that an ASC_APP_ID in the environment cannot point the listing
# tasks at another app.
export ASC_APP_ID = 1441084766

UDID = $(or $(shell scripts/simulator-udid.sh "$(DEVICE)" "$(RUNTIME)"),$(error No available simulator named "$(DEVICE)" $(RUNTIME)))
DERIVED_DATA = build/DerivedData
APP = $(DERIVED_DATA)/Build/Products/Debug-iphonesimulator/satvis.app
XCODEBUILD = xcodebuild -project satvis.xcodeproj -scheme satvis -derivedDataPath $(DERIVED_DATA) -destination id=$(UDID) CODE_SIGNING_ALLOWED=NO
# Unsigned, so it runs outside the sandbox, and keeps its files in the user's own
# Library under org.frcy.app.satvis.
MAC_APP = $(DERIVED_DATA)/Build/Products/Debug/Satvis.app
XCODEBUILD_MAC = xcodebuild -project satvis.xcodeproj -scheme satvis -derivedDataPath $(DERIVED_DATA) -destination platform=macOS CODE_SIGNING_ALLOWED=NO
SOURCES = satvis satvisUITests SatvisKit

.DEFAULT_GOAL := help

.PHONY: build test test-kit run compare build-mac run-mac fold unfold logs format lint screenshots screenshots-caption screenshots-upload screenshots-download metadata-download metadata-upload metadata-validate screenshots-validate release-check test-listing clean help

build: ## Build the app for the simulator | DEVICE RUNTIME UDID
	$(XCODEBUILD) build

test: test-kit ## Run the package tests, then the UI tests | DEVICE RUNTIME UDID
	$(XCODEBUILD) test

test-kit: ## Run the package tests on macOS
	swift test --package-path SatvisKit

run: export SIMCTL_CHILD_SATVIS_API = $(API)
run: build ## Build and launch the app on the simulator | DEVICE RUNTIME UDID API
	xcrun simctl boot $(UDID) 2>/dev/null || true
	xcrun simctl install $(UDID) $(APP)
	xcrun simctl launch --terminate-running-process $(UDID) org.frcy.app.satvis

compare: build ## Compare the globe's pixels with BASE's | BASE WAIT DEVICE RUNTIME UDID
	scripts/compare.sh $(UDID) $(BASE)

build-mac: ## Build the Mac app
	$(XCODEBUILD_MAC) build

run-mac: build-mac ## Build and open the Mac app | API
	open -n $(if $(API),--env SATVIS_API=$(API)) $(MAC_APP)

fold unfold: DEVICE = iPhone Duo
fold unfold: ## Close or open an iPhone Duo simulator | DEVICE RUNTIME UDID
	xcrun simctl boot $(UDID) 2>/dev/null || true
	xcrun simctl bootstatus $(UDID) >/dev/null
	swift scripts/hinge.swift $(UDID) $(if $(filter fold,$@),closed,open)

logs: ## Stream the app's log from the simulator | DEVICE RUNTIME UDID
	xcrun simctl spawn $(UDID) log stream --level debug --style compact --predicate 'subsystem == "org.frcy.app.satvis"'

format: ## Format the Swift sources
	swift format -i -r $(SOURCES)

lint: ## Check the Swift sources' format, as CI does
	swift format lint -r -s $(SOURCES)

screenshots: ## Take the App Store screenshots | SHOTS BASE_URL PLATFORM
	scripts/screenshots.sh $(SHOTS)

screenshots-caption: ## Rebuild captions from saved raw screenshots | SHOTS PLATFORM
	scripts/screenshots.sh --caption $(SHOTS)

screenshots-validate: ## Check all captioned screenshots offline | PLATFORM
	scripts/screenshots-upload.sh --validate

screenshots-upload: ## Replace the selected versions' screenshots | DRY_RUN PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/screenshots-upload.sh

screenshots-download: ## Download a version's screenshots | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/screenshots-download.sh

metadata-download: ## Download the listing's text to metadata/ | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-download.sh

metadata-validate: ## Check local listing text offline | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-upload.sh --validate

metadata-upload: ## Update the listing's text from metadata/ | DRY_RUN PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/metadata-upload.sh

release-check: ## Check Store readiness and URLs read-only | PLATFORM VERSION IOS_VERSION MACOS_VERSION
	scripts/release-check.sh

test-listing: ## Test listing scripts with a local asc stub
	scripts/test-listing.sh

clean: ## Delete the build and the screenshots
	rm -rf build screenshots SatvisKit/.build

help: ## List the tasks and the variables they take
	@echo "Usage: make <task> [VARIABLE=value ...]"
	@echo
	@echo Tasks:
	@awk -F ':.*## | \\| ' '/^[a-z -]+:.*## / { line = sprintf("  %-21s %-44s %s", $$1, $$2, $$3); sub(/ +$$/, "", line); print line }' $(MAKEFILE_LIST)
	@echo
	@echo Variables:
	@awk '/^## / { name = $$2; $$1 = $$2 = ""; sub(/^ +/, ""); printf "  %-21s %s\n", name, $$0 }' $(MAKEFILE_LIST)
