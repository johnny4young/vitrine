# Vitrine — developer tasks
#
# `project.yml` is the source of truth; `Vitrine.xcodeproj` is generated and
# git-ignored. See CONTRIBUTING.md.

PROJECT  := Vitrine.xcodeproj
SCHEME   := Vitrine
REPOSITORY_SCHEME := VitrineRepository
UI_SCHEME := VitrineUITests
CLI_SCHEME := VitrineCLI
XCODEGEN ?= $(shell [ -x "$(HOME)/.local/bin/xcodegen" ] && echo "$(HOME)/.local/bin/xcodegen" || echo xcodegen)
XCODEBUILD_EXTRA_FLAGS ?=

# Reuse one DerivedData directory across local git worktrees so Vitrine's build cache
# stays bounded on disk instead of duplicating per checkout. Left unset in CI.
ifndef CI
SHARED_DERIVED_DATA ?= $(HOME)/Library/Developer/Xcode/DerivedData/Vitrine-shared
SHARED_DERIVED_DATA_FLAG := $(if $(findstring -derivedDataPath,$(XCODEBUILD_EXTRA_FLAGS)),,$(if $(SHARED_DERIVED_DATA),-derivedDataPath "$(SHARED_DERIVED_DATA)",))
else
SHARED_DERIVED_DATA_FLAG :=
endif

# Use full Xcode for xcodebuild even when `xcode-select` points at the Command
# Line Tools (a common setup). Falls back to whatever xcode-select reports.
XCODE_DEVELOPER := $(or $(DEVELOPER_DIR),$(shell [ -d "/Applications/Xcode.app/Contents/Developer" ] \
	&& echo "/Applications/Xcode.app/Contents/Developer" || xcode-select -p))
XCODEBUILD := env DEVELOPER_DIR="$(XCODE_DEVELOPER)" xcodebuild
SWIFTFORMAT := env DEVELOPER_DIR="$(XCODE_DEVELOPER)" xcrun swift-format

# Optional .xcresult capture. Set RESULT_BUNDLE=<path> on the `make`
# command line and the `build`, `build-release`, `build-ui-tests`, `test`,
# `test-coverage`, and `test-ui` targets append `-resultBundlePath` so CI can upload
# the bundle on failure. xcodebuild requires the path to not already exist, so each target
# removes a stale bundle first.
# Unset (a normal local `make`), RESULT_BUNDLE_FLAG expands to nothing and the
# invocation is unchanged.
RESULT_BUNDLE_FLAG := $(if $(RESULT_BUNDLE),-resultBundlePath "$(RESULT_BUNDLE)")

# Canonical strict visual-tour outputs. The XCTest runner always retains images in
# the result bundle; scripts/validate-screenshot-tour.py exports friendly PNG names
# from that bundle after proving the required set is complete.
VISUAL_OUTPUT ?= build/screenshot-tour
VISUAL_RESULT_BUNDLE ?= build/screenshot-tour.xcresult

# Coverage remains separate from the fast `make test` lane. Unlike optional
# diagnostic result bundles, this bundle is mandatory because the guard parses its
# xccov report and raw line archive. CI passes the explicit supported-platform key;
# local runs use the Tahoe baseline on macOS 26 and later.
COVERAGE_RESULT_BUNDLE ?= $(or $(RESULT_BUNDLE),build/test-coverage.xcresult)
COVERAGE_PLATFORM ?= $(shell major=$$(sw_vers -productVersion 2>/dev/null | cut -d. -f1); \
	case "$$major" in (''|*[!0-9]*) echo unsupported ;; \
	(*) if [ "$$major" -ge 26 ]; then echo tahoe; else echo unsupported; fi ;; esac)
COVERAGE_BASELINE ?= scripts/coverage-baselines/$(COVERAGE_PLATFORM).json
COVERAGE_BASE_REF_FLAG := $(if $(COVERAGE_BASE_REF),--base-ref "$(COVERAGE_BASE_REF)",)
# CI keeps instrumented products apart so its uninstrumented build stays reusable.
COVERAGE_DERIVED_DATA_FLAG := $(if $(COVERAGE_DERIVED_DATA),-derivedDataPath "$(COVERAGE_DERIVED_DATA)",)

# Dynamic-memory evidence is intentionally local and review-driven. It reuses the normal
# Debug build and resolved exact package checkouts, then launches under `leaks`; optional
# MEMORY_BASELINE points at an earlier report.json for same-environment/same-journey
# deltas. MEMORY_JOURNEY selects one of the four bounded journeys below.
MEMORY_OUTPUT ?= build/memory-smoke
MEMORY_JOURNEY ?= editor-snapshot
MEMORY_BASELINE_FLAG := $(if $(MEMORY_BASELINE),--baseline "$(MEMORY_BASELINE)",)
MEMORY_ITERATIONS_FLAG := $(if $(MEMORY_ITERATIONS),--iterations "$(MEMORY_ITERATIONS)",)

# The entitlements file the Vitrine target signs with, consumed by project.yml as
# ${VITRINE_ENTITLEMENTS_FILE} (XcodeGen resolves it to a literal at generate time,
# so there is no xcodebuild build-time variable that the CI runner stalls on). The
# default is the minimal App Store / minimal set; scripts/build-dmg.sh exports the
# direct-download superset (network + Sparkle XPC) before generating.
export VITRINE_ENTITLEMENTS_FILE ?= Vitrine/Resources/Vitrine.entitlements

# The direct-download license-signing private key (base64 of the raw Ed25519 32 bytes),
# consumed by project.yml as ${VITRINE_LICENSE_SIGNING_KEY} → the Info.plist's
# VitrineLicenseSigningKey (embedded-key activation model). Empty by default, so a normal/CI build
# cannot mint a license token and stays free; the release machine exports the real key
# before `make` / scripts/build-dmg.sh. Never store the real value in the repo — see
# docs/ACTIVATION.md.
export VITRINE_LICENSE_SIGNING_KEY ?=
# Polar Customer Portal identifiers and checkout URL injected into Info.plist at release time.
# Empty by default so unconfigured builds fail closed without contacting Polar.
export VITRINE_POLAR_ORGANIZATION_ID ?=
export VITRINE_POLAR_BENEFIT_ID ?=
export VITRINE_POLAR_CHECKOUT_URL ?=

.DEFAULT_GOAL := all
.PHONY: test-repository sanitizer-check test-ci-coverage test-lanes-check test-goldens golden-check all bootstrap project open build build-release cli test test-coverage coverage-check swift-features-check test-asan test-tsan build-ui-tests test-ui test-visual ui-test-preflight-check screenshot-tour-check perf perf-check memory-smoke memory-smoke-all memory-soak-matrix memory-smoke-check build-boundaries build-boundaries-check informational-update-check appcast-requirements-check ci-changes-check dependency-freshness-check check-pr-fast-check site-deploy-check commit-ci-check project-version-check bump bump-check qa-handoff-check qa-sequoia-vm record-goldens gallery site-test format lint-scripts lint-swift lint check-pr check-pr-fast check-pr-full hygiene changelog-check icon clean clean-derived

## all: generate the project and open it in Xcode (default)
all: open

## bootstrap: verify required tooling is installed
bootstrap:
	@./scripts/verify-xcodegen-version.sh "$(XCODEGEN)"

## project: generate Vitrine.xcodeproj from project.yml
project: bootstrap
	./scripts/fetch-sparkle.sh
	./scripts/fetch-ghostty-vt.sh
	$(XCODEGEN) generate

## open: open the generated project in Xcode
open: project
	open $(PROJECT)

## build: headless Debug compile-check via xcodebuild (no signing)
## Set RESULT_BUNDLE=<path> to also write an .xcresult bundle.
build: project
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) $(RESULT_BUNDLE_FLAG) build

## test-repository: run only the hostless repository-contract suites
test-repository: project
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	$(XCODEBUILD) -project $(PROJECT) -scheme $(REPOSITORY_SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage NO $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) $(RESULT_BUNDLE_FLAG) test

## build-release: compile the optimized Apple-silicon app without signing
## This gate catches optimizer-only failures that Debug cannot expose before
## packaging starts.
## Set RESULT_BUNDLE=<path> to also write an .xcresult bundle.
build-release: project
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO \
		ONLY_ACTIVE_ARCH=NO ARCHS=arm64 $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) $(RESULT_BUNDLE_FLAG) build

## cli: build the command-line renderer. The built `vitrine-cli` binary lands
## in DerivedData next to its bundled Fonts/ and HighlightJS/ resources; the
## xcodebuild log's final line prints CODESIGNING_FOLDER_PATH, or use:
##   xcodebuild -project $(PROJECT) -scheme $(CLI_SCHEME) -showBuildSettings | \
##     awk '/ BUILT_PRODUCTS_DIR /{print $$3"/vitrine-cli"}'
cli: project
	$(XCODEBUILD) -project $(PROJECT) -scheme $(CLI_SCHEME) -configuration Debug \
		-destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) build

## test: run the unit test suite without coverage (fast local feedback)
## Swift Testing parallelizes suites across threads by default. Several suites
## measure and rasterize text through CoreText (NSString.size(withAttributes:),
## ImageRenderer), and CoreText's typesetter is not safe to drive concurrently
## from multiple threads: under load it intermittently throws
## NSInvalidArgumentException ("attempt to insert nil object") from an unrelated
## text-measurement call, crashing the run. Production never hits this — every
## such call happens on the main actor inside SwiftUI `body` — so the fix belongs
## in how the harness schedules tests, not in product code. Pinning the
## parallelization width to 1 serializes the run and removes the race; the suite
## is dominated by serial main-actor rendering, so wall-clock cost is negligible.
## Xcode 26 can occasionally hang while finalizing coverage after every test has
## passed. Keep the default developer loop deterministic by disabling coverage
## explicitly; `test-coverage` is the CI parity lane that retains it.
## Set RESULT_BUNDLE=<path> to also write an .xcresult bundle.
## Set TEST_SKIP="<bundle/suite/test()> ..." to skip named tests, or TEST_ONLY to run only them.
TEST_SELECTION_FLAGS = $(foreach t,$(TEST_SKIP),'-skip-testing:$(t)') $(foreach t,$(TEST_ONLY),'-only-testing:$(t)')
test: project
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	env SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage NO $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) $(RESULT_BUNDLE_FLAG) $(TEST_SELECTION_FLAGS) test

## test-coverage: run the complete suite and enforce fail-closed coverage policy
## This intentionally uses the same serial scheduling as `test`, but overrides
## the scheme explicitly so a future project setting cannot silently disable CI
## coverage. The result bundle is mandatory: the guard fails if xccov cannot read
## it, rejects a production-target drop over one percentage point, and requires
## 80% coverage for changed executable lines in critical non-visual logic.
## The instrumented test host runs without the product sandbox only in this lane.
## Otherwise privacy-hardened macOS hosts can prevent xcodebuild from retrieving
## the raw profile from the app container, leaving an unreadable coverage archive.
## These command-line overrides do not change the generated product configuration.
test-coverage: project
	@test -f "$(COVERAGE_BASELINE)" || { \
		echo "Unsupported coverage platform '$(COVERAGE_PLATFORM)' or missing baseline: $(COVERAGE_BASELINE)" >&2; \
		exit 1; \
	}
	@rm -rf "$(COVERAGE_RESULT_BUNDLE)" "$(COVERAGE_RESULT_BUNDLE).lane.json"
	env SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage YES \
		CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO $(XCODEBUILD_EXTRA_FLAGS) \
		$(COVERAGE_DERIVED_DATA_FLAG) \
		-resultBundlePath "$(COVERAGE_RESULT_BUNDLE)" $(COVERAGE_TEST_SELECTION) test
	python3 scripts/check-coverage.py \
		--result-bundle "$(COVERAGE_RESULT_BUNDLE)" \
		--baseline "$(COVERAGE_BASELINE)" \
		$(COVERAGE_BASE_REF_FLAG)

## test-ci-coverage: coverage without suites qualified in dedicated CI lanes.
## Local test/test-coverage remain complete; the CI entry point verifies nonempty
## execution of every test bundle and rejects accidental overlap with those lanes.
test-ci-coverage: COVERAGE_TEST_SELECTION = $(shell python3 scripts/check-test-lanes.py --lane coverage --selection)
test-ci-coverage: test-coverage
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/check-test-lanes.py \
		--lane coverage --result-bundle "$(COVERAGE_RESULT_BUNDLE)"

test-lanes-check:
	python3 scripts/check-test-lanes.py --self-test

## coverage-check: validate parser, scope, and fail-closed behavior without Xcode
coverage-check:
	python3 scripts/check-coverage.py --self-test

# Sanitizers intentionally exercise focused model, parser, file-safety, and
# asynchronous-lifecycle suites instead of the full AppKit/WebKit UI host. The
# weekly/manual hosted workflow retains each result bundle. These lanes are
# non-required early warnings until their runner stability has been established.
# One manifest drives both xcodebuild selection and the executed-suite gate.
ASAN_TEST_SELECTION = $(shell python3 scripts/check-sanitizer-results.py --lane asan --print-selection)
TSAN_TEST_SELECTION = $(shell python3 scripts/check-sanitizer-results.py --lane tsan --print-selection)
ASAN_RESULT_BUNDLE ?= $(or $(RESULT_BUNDLE),build/asan.xcresult)
TSAN_RESULT_BUNDLE ?= $(or $(RESULT_BUNDLE),build/tsan.xcresult)

## test-asan: run focused allocation/input/parser logic under Address Sanitizer
test-asan: project
	@test -n "$(ASAN_TEST_SELECTION)" || { echo "Empty ASAN test selection" >&2; exit 1; }
	@rm -rf "$(ASAN_RESULT_BUNDLE)" "$(ASAN_RESULT_BUNDLE).execution.json"
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage NO \
		-enableAddressSanitizer YES $(XCODEBUILD_EXTRA_FLAGS) \
		-resultBundlePath "$(ASAN_RESULT_BUNDLE)" \
		$(ASAN_TEST_SELECTION) test
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/check-sanitizer-results.py \
		--lane asan --result-bundle "$(ASAN_RESULT_BUNDLE)"

## test-tsan: run focused cancellation/waiter lifecycle logic under Thread Sanitizer
test-tsan: project
	@test -n "$(TSAN_TEST_SELECTION)" || { echo "Empty TSAN test selection" >&2; exit 1; }
	@rm -rf "$(TSAN_RESULT_BUNDLE)" "$(TSAN_RESULT_BUNDLE).execution.json"
	$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage NO \
		-enableThreadSanitizer YES $(XCODEBUILD_EXTRA_FLAGS) \
		-resultBundlePath "$(TSAN_RESULT_BUNDLE)" \
		$(TSAN_TEST_SELECTION) test
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/check-sanitizer-results.py \
		--lane tsan --result-bundle "$(TSAN_RESULT_BUNDLE)"

## sanitizer-check: prove empty, omitted, skipped and malformed result selections fail
sanitizer-check:
	python3 scripts/check-sanitizer-results.py --self-test

## build-ui-tests: compile UI tests without requiring local automation permission
## Set RESULT_BUNDLE=<path> to also write an .xcresult bundle.
build-ui-tests: project
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	$(XCODEBUILD) -project $(PROJECT) -scheme $(UI_SCHEME) -configuration Debug \
		-destination 'platform=macOS' $(SHARED_DERIVED_DATA_FLAG) \
		$(XCODEBUILD_EXTRA_FLAGS) $(RESULT_BUNDLE_FLAG) build-for-testing

## test-ui: run the UI smoke tests (XCTest/XCUIAutomation)
## The first local run prompts for the macOS automation permission (grant it
## once); the hosted CI images are provisioned for headless automation, so the
## `UI tests` job in ci.yml runs this on every PR/push — see docs/RELEASING.md.
## Set RESULT_BUNDLE=<path> to also write an .xcresult bundle.
## Set TEST_UI_SKIP="<test> <test>" to skip named tests when a display cannot
## host one (the display-geometry-sensitive tests skip themselves below the
## editor's minimum supported display; CI runs the full suite unskipped).
TEST_UI_SKIP_FLAGS = $(foreach t,$(TEST_UI_SKIP),-skip-testing:VitrineUITests/VitrineUITests/$(t))
## Set TEST_UI_ONLY="<Class/test> <Class> ..." to run only those (CI's pull-request selection).
TEST_UI_ONLY_FLAGS = $(foreach t,$(TEST_UI_ONLY),'-only-testing:VitrineUITests/$(t)')
test-ui: project
	python3 scripts/check-ui-test-environment.py
	@$(if $(RESULT_BUNDLE),rm -rf "$(RESULT_BUNDLE)")
	$(XCODEBUILD) -project $(PROJECT) -scheme $(UI_SCHEME) -configuration Debug \
		-destination 'platform=macOS' $(XCODEBUILD_EXTRA_FLAGS) \
		$(RESULT_BUNDLE_FLAG) $(TEST_UI_SKIP_FLAGS) $(TEST_UI_ONLY_FLAGS) test

## ui-test-preflight-check: validate foreign-runner detection without inspecting live processes
ui-test-preflight-check:
	python3 scripts/check-ui-test-environment.py --self-test

## screenshot-tour-check: validate the required screenshot manifest and source contract
screenshot-tour-check:
	python3 scripts/validate-screenshot-tour.py \
		--manifest UITests/ScreenshotTourManifest.json \
		--source UITests/ScreenshotTourUITests.swift

## test-visual: run the strict visual tour and export its complete xcresult evidence
## Missing states, foreground-app contamination, duplicate images, invalid PNGs,
## and source/manifest drift all fail this gate. Friendly PNGs land in
## VISUAL_OUTPUT; override VISUAL_RESULT_BUNDLE to retain the raw bundle elsewhere.
test-visual: project screenshot-tour-check
	python3 scripts/check-ui-test-environment.py
	@rm -rf "$(VISUAL_OUTPUT)" "$(VISUAL_RESULT_BUNDLE)"
	@status=0; \
		env TEST_RUNNER_VITRINE_SCREENSHOT_DIR="$(abspath $(VISUAL_OUTPUT))" \
		$(XCODEBUILD) -project $(PROJECT) -scheme $(UI_SCHEME) -configuration Debug \
			-destination 'platform=macOS' $(XCODEBUILD_EXTRA_FLAGS) \
			-resultBundlePath "$(VISUAL_RESULT_BUNDLE)" \
			-only-testing:VitrineUITests/ScreenshotTourUITests test || status=$$?; \
		python3 scripts/validate-screenshot-tour.py \
			--manifest UITests/ScreenshotTourManifest.json \
			--source UITests/ScreenshotTourUITests.swift \
			--result-bundle "$(VISUAL_RESULT_BUNDLE)" \
			--output "$(VISUAL_OUTPUT)" || status=$$?; \
		exit $$status

## perf: run only the render-latency performance budget
## Documented budget: default render target 300 ms after warm-up (PERF WARN past
## it); the suite fails only past the hard ceiling. Grep the log for `PERF`/`PERF
## WARN` lines, which carry median/p95 for each representative fixture.
## Serialized like `test` (see that target's CoreText rationale): the perf suite
## is CoreText-heavy, and a serial run also keeps latency numbers comparable.
PERF_RESULT_BUNDLE ?= $(or $(RESULT_BUNDLE),build/perf.xcresult)
PERF_TEST_SELECTION = $(shell python3 scripts/check-test-lanes.py --lane performance --selection)
perf: project
	@test -n "$(PERF_TEST_SELECTION)" || { echo "Empty performance selection" >&2; exit 1; }
	@rm -rf "$(PERF_RESULT_BUNDLE)" "$(PERF_RESULT_BUNDLE).lane.json"
	env SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		TEST_RUNNER_SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH=1 \
		$(XCODEBUILD) -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-destination 'platform=macOS' -enableCodeCoverage NO $(XCODEBUILD_EXTRA_FLAGS) \
		-resultBundlePath "$(PERF_RESULT_BUNDLE)" $(PERF_TEST_SELECTION) test
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/check-test-lanes.py \
		--lane performance --result-bundle "$(PERF_RESULT_BUNDLE)"

## swift-features-check: validate the upcoming-feature log guard without Xcode. CI runs
## the guard itself on the Debug build log.
swift-features-check:
	node scripts/check-swift-features.mjs --self-test

## perf-check: validate the performance drift comparison without Xcode. CI runs
## scripts/check-perf.py against scripts/perf-baselines/<platform>.json after `make perf`.
perf-check:
	python3 scripts/check-perf.py --self-test

## memory-smoke: capture an editor memgraph and parsed at-exit leak evidence
## This is an evidence lane, not a zero-leak gate: Apple/WebKit roots and reachable
## growth require human classification. Compare a prior same-environment report with
## MEMORY_BASELINE=build/memory-smoke/<run>/report.json. Use
## MEMORY_JOURNEY=image-import-cycle for repeated isolated image import/decode evidence.
memory-smoke: build memory-smoke-check
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/run-memory-smoke.py \
		--project "$(PROJECT)" --scheme "$(SCHEME)" --configuration Debug \
		--output "$(MEMORY_OUTPUT)" --journey "$(MEMORY_JOURNEY)" \
		$(MEMORY_ITERATIONS_FLAG) $(MEMORY_BASELINE_FLAG)

## memory-smoke-all: capture all five bounded journeys sequentially against one clean build
## Baselines are intentionally per-journey; use memory-smoke when comparing one report.
memory-smoke-all: build memory-smoke-check
	@set -e; for journey in editor-snapshot image-import-cycle window-churn web-snapshot-cycle large-document-cycle; do \
		echo "==> memory smoke: $$journey"; \
		env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/run-memory-smoke.py \
			--project "$(PROJECT)" --scheme "$(SCHEME)" --configuration Debug \
			--output "$(MEMORY_OUTPUT)" --journey "$$journey"; \
	done

## memory-soak-matrix: record longitudinal 20/50/100 lifecycle profiles
## Runs four teardown-heavy journeys sequentially; generated memgraphs and JSON remain ignored.
memory-soak-matrix: build memory-smoke-check
	@set -e; for journey in image-import-cycle window-churn web-snapshot-cycle large-document-cycle; do \
		for iterations in 20 50 100; do \
			echo "==> memory soak: $$journey ($$iterations iterations)"; \
			env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/run-memory-smoke.py \
				--project "$(PROJECT)" --scheme "$(SCHEME)" --configuration Debug \
				--output "$(MEMORY_OUTPUT)" --journey "$$journey" \
				--iterations "$$iterations" --launch-timeout 900 --analysis-timeout 300; \
		done; \
	done

## memory-smoke-check: validate the parser and baseline comparison without launching UI
memory-smoke-check:
	python3 scripts/run-memory-smoke.py --self-test

## build-boundaries: measure clean/no-op/incremental builds and focused test startup
## in disposable DerivedData. The JSON report and complete logs stay under ignored
## build/ paths. The default is seven samples; override it with
## BUILD_BOUNDARY_RUNS=<n>. Set
## BUILD_BOUNDARY_BASELINE=<report.json> to compare medians with an earlier run.
build-boundaries: project
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/measure-build-boundaries.py \
		--runs "$(or $(BUILD_BOUNDARY_RUNS),7)" $(if $(BUILD_BOUNDARY_BASELINE),--baseline "$(BUILD_BOUNDARY_BASELINE)",)

## build-boundaries-check: validate the metric/statistics helpers without invoking Xcode
build-boundaries-check:
	python3 scripts/measure-build-boundaries.py --self-test

## informational-update-check: validate the appcast rewrite that reaches hosts whose updater cannot install
informational-update-check:
	python3 scripts/mark-informational-update.py --self-test

## appcast-requirements-check: validate the guard that keeps updates off unsupported Macs
appcast-requirements-check:
	python3 scripts/check-appcast-requirements.py --self-test

## ci-changes-check: validate the pull-request classifier that skips the macOS gates
ci-changes-check:
	bash scripts/classify-ci-changes.sh --self-test

## dependency-freshness-check: validate the pinned-dependency drift and checksum report offline
dependency-freshness-check:
	bash scripts/test-dependency-freshness.sh

## check-pr-fast-check: validate the local fast-gate diff selector
check-pr-fast-check:
	bash scripts/check-pr-fast.sh --self-test

## site-deploy-check: validate the decision that lets the website deploy to production
site-deploy-check:
	bash scripts/site-deploy-decision.sh --self-test

## bump: rewrite the mechanical release version sites (VERSION=x.y.z BUILD=n)
bump:
	@[ -n "$(VERSION)" ] && [ -n "$(BUILD)" ] || { echo "usage: make bump VERSION=x.y.z BUILD=n"; exit 2; }
	./scripts/bump-version.sh "$(VERSION)" "$(BUILD)"

## bump-check: verify the version bump rewrites against the real file shapes
bump-check:
	./scripts/bump-version.sh --self-test

## project-version-check: verify the single MARKETING_VERSION parser
project-version-check:
	./scripts/project-version.sh --self-test

## commit-ci-check: validate the release gate's reading of a commit's CI check runs
commit-ci-check:
	python3 scripts/verify-commit-ci.py --self-test

## qa-handoff-check: validate clean-Mac WebKit fixtures and structured log templates
qa-handoff-check:
	./scripts/build-qa-handoff.sh --self-test

## qa-sequoia-vm: smoke-test the host-built app/CLI inside an isolated VMPal Sequoia clone (0 GB persisted)
qa-sequoia-vm:
	./scripts/qa-sequoia-vm.sh

## test-goldens: require qualified pixel comparisons; use GOLDEN_MODE=smoke for render-only
test-goldens: project
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" GOLDEN_MODE="$(or $(GOLDEN_MODE),strict)" \
		XCODEBUILD_EXTRA_FLAGS="$(XCODEBUILD_EXTRA_FLAGS)" \
		RESULT_BUNDLE="$(or $(RESULT_BUNDLE),build/goldens.xcresult)" bash scripts/test-goldens.sh

## golden-check: reject missing, unqualified or smoke-only comparison receipts
golden-check:
	python3 scripts/check-golden-results.py --self-test
	python3 scripts/check-golden-results.py --check-fixtures

## record-goldens: export complete synthetic export/social fixtures from xcresult attachments
## Run on the intended image, inspect every candidate, then commit the reviewed baseline.
## GOLDEN_DEST_ROOT may point outside the source tree for review-only candidates.
record-goldens: project
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" PROJECT="$(PROJECT)" SCHEME="$(SCHEME)" \
		bash scripts/record-goldens.sh

## gallery: (re)generate the launch-gallery design-QA samples + manifest
## The single command that refreshes the README/release-notes screenshot evidence.
## It runs only the opt-in generator test (gated by VITRINE_GENERATE_GALLERY)
## through the real export pipeline, then copies the staged PNGs and the manifest
## into Tests/Fixtures/Samples/. Like record-goldens, the generator stages files in
## the sandboxed test host's container temp, so the copy step is handled by
## scripts/generate-launch-gallery.swift. Run this when a deliberate visual change
## lands, then review and commit the diff.
gallery: project
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" PROJECT="$(PROJECT)" SCHEME="$(SCHEME)" \
		swift scripts/generate-launch-gallery.swift

## site-test: type-check, build, and validate the static Astro website
site-test:
	cd site && npm test

## format: format Swift sources in place (Apple swift-format)
format:
	$(SWIFTFORMAT) format --in-place --recursive Vitrine VitrineDomain VitrineRendering VitrineCLI VitrineMenuBarHelper DomainTests RenderingTests RepositoryTests Tests UITests

LINT_SCRIPTS := documentation-ui-profile-check sanitizer-check test-lanes-check golden-check hygiene project-version-check bump-check perf-check coverage-check swift-features-check build-boundaries-check informational-update-check appcast-requirements-check ci-changes-check dependency-freshness-check check-pr-fast-check site-deploy-check commit-ci-check qa-handoff-check memory-smoke-check ui-test-preflight-check screenshot-tour-check

## lint-scripts: run all repository script and metadata self-tests (safe with -j)
lint-scripts: $(LINT_SCRIPTS)

## lint-swift: lint Swift sources with Apple swift-format
lint-swift:
	$(SWIFTFORMAT) lint --strict --recursive Vitrine VitrineDomain VitrineRendering VitrineCLI VitrineMenuBarHelper DomainTests RenderingTests RepositoryTests Tests UITests

## lint: lint Swift sources and tracked repository metadata (fails on issues)
lint: lint-scripts lint-swift

## check-pr: full local pre-PR gate (static checks, formatting, and unit tests)
check-pr: lint test

## check-pr-fast: run parallel script lint, swift-format, and the minimal test target for the current diff
check-pr-fast:
	$(MAKE) -j4 lint-scripts
	$(MAKE) lint-swift
	bash scripts/check-pr-fast.sh --run

## check-pr-full: full local pre-release/high-risk PR gate (lint, Release build, and unit suite)
check-pr-full: lint build-release test

## hygiene: reject private planning identifiers and tracked planning artifacts
hygiene:
	./scripts/check-repository-hygiene.sh

## changelog-check: validate release version and changelog link traceability
changelog-check:
	@cl=$$(grep -m1 -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' CHANGELOG.md | grep -oE '[0-9]+\.[0-9]+\.[0-9]+'); \
	mv=$$(./scripts/project-version.sh); \
	grep -q '^## \[Unreleased\]' CHANGELOG.md || { echo "✗ CHANGELOG.md is missing an [Unreleased] section"; exit 1; }; \
	[ -n "$$cl" ] || { echo "✗ no released '## [x.y.z]' heading in CHANGELOG.md"; exit 1; }; \
	[ "$$cl" = "$$mv" ] || { echo "✗ CHANGELOG top ($$cl) != MARKETING_VERSION ($$mv)"; exit 1; }; \
	grep -q "^\[Unreleased\]: https://github.com/johnny4young/vitrine/compare/v$$mv\.\.\.HEAD$$" CHANGELOG.md || \
		{ echo "✗ [Unreleased] compare link must start at v$$mv"; exit 1; }; \
	for version in $$(grep -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' CHANGELOG.md | grep -oE '[0-9]+\.[0-9]+\.[0-9]+'); do \
		grep -q "^\[$$version\]: https://" CHANGELOG.md || \
			{ echo "✗ CHANGELOG release $$version has no link definition"; exit 1; }; \
	done; \
	echo "✓ CHANGELOG $$cl matches MARKETING_VERSION $$mv and all release links are defined"

## icon: regenerate the app icon set (scripts/make-appicon.swift)
icon:
	swift scripts/make-appicon.swift

## clean: remove the generated project and workspace build artifacts
clean:
	rm -rf $(PROJECT) build DerivedData

## clean-derived: remove the shared local Vitrine DerivedData cache
clean-derived:
	@test -n "$(SHARED_DERIVED_DATA)" && rm -rf "$(SHARED_DERIVED_DATA)" || true

# Controlled WebKit tests use only an owned loopback fixture. A missing or skipped
# scenario fails receipt validation, even when xcodebuild exits successfully.
WEB_CAPTURE_OUTPUT ?= build/web-capture
WEB_CAPTURE_HOST_FLAGS ?=
.PHONY: test-web-capture web-capture-check
web-capture-check:
	python3 scripts/test-web-capture.py --self-test

test-web-capture: project web-capture-check
	python3 scripts/web-capture-fixture-test.py
	env DEVELOPER_DIR="$(XCODE_DEVELOPER)" python3 scripts/test-web-capture.py \
		--output "$(WEB_CAPTURE_OUTPUT)" $(WEB_CAPTURE_HOST_FLAGS)

## documentation-ui-profile-check: validate the documentation UI timing summarizer without Xcode
## It also proves the summarizer's state and phase labels still match the markers the
## UI test emits, so a renamed phase cannot silently make CI logs unsummarizable.
.PHONY: documentation-ui-profile-check
documentation-ui-profile-check:
	node scripts/summarize-documentation-ui.mjs --self-test
