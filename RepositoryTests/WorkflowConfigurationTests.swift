import Foundation
import Testing

/// CI hardening and GitHub Actions observability.
///
/// These tests assert that the committed GitHub Actions workflows, the `Makefile`,
/// and `docs/RELEASING.md` retain the repository's release requirements,
/// so a future edit that drops the manual full-suite dispatch, the release gate, the
/// toolchain logging, the SPM cache, the `.xcresult` upload, or the UI-test policy fails
/// the unit suite rather than silently weakening CI.
///
/// They read the committed files from the source tree (anchored to this file via
/// `#filePath`, like `PrivacyManifestTests` / `LocalizationTests`) rather than any
/// built bundle. Full YAML *syntax* validation runs in CI itself (the
/// "Validate workflow YAML" step parses each workflow and local action with Ruby's
/// standard-library YAML parser); here we additionally guard against tab-indentation — a
/// YAML syntax error the targeted structural reads below would not otherwise catch.
@Suite("CI workflow configuration")
struct WorkflowConfigurationTests {

    // MARK: - Repository anchoring

    /// The repository root, anchored to this file (`<repo>/Tests/…`).
    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Tests/
            .deletingLastPathComponent()  // repo root
    }

    private static func url(_ components: String...) -> URL {
        components.reduce(repositoryRoot) { $0.appendingPathComponent($1) }
    }

    private static func text(_ components: String...) throws -> String {
        try String(
            contentsOf: components.reduce(repositoryRoot) { $0.appendingPathComponent($1) },
            encoding: .utf8)
    }

    private static func ci() throws -> String {
        try text(".github", "workflows", "ci.yml")
    }

    private static func release() throws -> String {
        try text(".github", "workflows", "release.yml")
    }

    private static func appstore() throws -> String {
        try text(".github", "workflows", "appstore.yml")
    }

    private static func deploySite() throws -> String {
        try text(".github", "workflows", "deploy-site.yml")
    }

    private static func freshness() throws -> String {
        try text(".github", "workflows", "dependency-freshness.yml")
    }

    private static func xcode27Preview() throws -> String {
        try text(".github", "workflows", "xcode-27-preview.yml")
    }

    private static func sanitizers() throws -> String {
        try text(".github", "workflows", "sanitizers.yml")
    }

    /// The shared macOS toolchain setup every building job runs right after checkout.
    private static let toolchainActionReference = "uses: ./.github/actions/setup-macos-toolchain"

    private static func toolchainAction() throws -> String {
        try text(".github", "actions", "setup-macos-toolchain", "action.yml")
    }

    /// Every workflow, discovered on disk so a scan that must cover all of them cannot
    /// silently skip one added later.
    private static func workflows() throws -> [(String, String)] {
        let directory = url(".github", "workflows")
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".yml") || $0.hasSuffix(".yaml") }
            .sorted()
        try #require(!names.isEmpty, "no workflow found in \(directory.path)")
        return try names.map { ($0, try text(".github", "workflows", $0)) }
    }

    /// Every local composite action's metadata, discovered on disk so a scan that must cover
    /// all of them cannot silently skip one added later. GitHub reads either extension.
    private static func compositeActions() throws -> [(String, String)] {
        let directory = url(".github", "actions")
        let files = try FileManager.default.subpathsOfDirectory(atPath: directory.path).sorted()
        let manifests = files.filter {
            ["action.yml", "action.yaml"].contains(url($0).lastPathComponent)
        }
        for name in Set(files.filter { $0.contains("/") }.map { $0.prefix { $0 != "/" } }) {
            try #require(
                manifests.contains { $0.hasPrefix("\(name)/") }, "actions/\(name) has no manifest")
        }
        return try manifests.map { ("actions/\($0)", try text(".github", "actions", $0)) }
    }

    /// One top-level job's text, from its `  <name>:` line up to the next job.
    private static func job(_ name: String, in workflow: String) throws -> String {
        let start = try #require(workflow.range(of: "\n  \(name):\n"), "no `\(name)` job")
        let nextJob = try Regex(#"\n  [A-Za-z0-9_-]+:\n"#)
        let end = workflow[start.upperBound...].firstMatch(of: nextJob)?.range.lowerBound
        return String(workflow[start.lowerBound..<(end ?? workflow.endIndex)])
    }

    /// The `default:` of one toolchain-action input, read from that input's own block.
    private static func toolchainInputDefault(_ input: String) throws -> String {
        let action = try toolchainAction()
        let start = try #require(
            action.range(of: "\n  \(input):\n"), "the action has no `\(input)` input")
        let nextKey = try Regex(#"\n(?:  )?[A-Za-z0-9_-]+:"#)
        let end =
            action[start.upperBound...].firstMatch(of: nextKey)?.range.lowerBound ?? action.endIndex
        let line = try #require(
            action[start.upperBound..<end].split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { $0.hasPrefix("default:") },
            "`\(input)` declares no default")
        return String(line.dropFirst("default:".count)).trimmingCharacters(in: .whitespaces)
    }

    /// Expects `job` to check out, then run the shared toolchain action exactly once, before
    /// `firstBuild`. A local action is read from the workspace, so it only exists after
    /// checkout, and the toolchain must be on record before anything builds.
    private static func expectToolchainSetUp(
        in job: String, before firstBuild: String, label: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #expect(
            job.components(separatedBy: toolchainActionReference).count - 1 == 1,
            "\(label) must set up the toolchain exactly once through the shared action",
            sourceLocation: sourceLocation)
        let checkout = try #require(
            job.range(of: "uses: actions/checkout@"), "\(label) has no checkout step",
            sourceLocation: sourceLocation)
        let setup = try #require(
            job.range(of: toolchainActionReference),
            "\(label) must set up the toolchain through the shared action",
            sourceLocation: sourceLocation)
        let build = try #require(
            job.range(of: firstBuild), "\(label) no longer contains `\(firstBuild)`",
            sourceLocation: sourceLocation)
        #expect(
            checkout.lowerBound < setup.lowerBound,
            "\(label) must check out before it can use a local action",
            sourceLocation: sourceLocation)
        #expect(
            setup.lowerBound < build.lowerBound,
            "\(label) must record the toolchain before building",
            sourceLocation: sourceLocation)
    }

    private static func makefile() throws -> String {
        try text("Makefile")
    }

    private static func releasingDoc() throws -> String {
        try text("docs", "RELEASING.md")
    }

    private static func coverageGuard() throws -> String {
        try text("scripts", "check-coverage.py")
    }

    // MARK: - YAML well-formedness guard (tabs)

    /// YAML forbids tab characters for indentation; a stray tab is a syntax error that
    /// the CI Ruby parse would reject. Guard it here too so the failure is local and
    /// fast. (Structural correctness beyond this is covered by the targeted reads below
    /// and by the CI parse step.)
    @Test func workflowYAMLUsesNoTabIndentation() throws {
        for (name, body) in try Self.workflows() + Self.compositeActions() {
            for (index, line) in body.components(separatedBy: .newlines).enumerated() {
                let indentation = line.prefix { $0 == " " || $0 == "\t" }
                #expect(
                    !indentation.contains("\t"),
                    "\(name) line \(index + 1) uses a tab for indentation, which is invalid YAML")
            }
        }
    }

    // MARK: - Contract: log exact macOS / Xcode versions before building

    /// The CI workflow must record the exact toolchain (macOS image, Xcode, Swift)
    /// before it builds. The explicit OS labels still receive rolling image/toolchain
    /// updates, so each result must remain traceable to the versions it exercised.
    /// The probe lives in the shared toolchain action, which both jobs run first.
    @Test func ciLogsExactToolchainVersionsBeforeBuilding() throws {
        let action = try Self.toolchainAction()
        #expect(action.contains("sw_vers"), "CI must log the macOS version (sw_vers)")
        #expect(action.contains("xcodebuild -version"), "CI must log the Xcode version")
        #expect(action.contains("swift --version"), "CI must log the Swift version")
        #expect(
            action.contains(#"} | tee -a "$GITHUB_STEP_SUMMARY""#),
            "the toolchain record must reach the job summary")

        let ci = try Self.ci()
        try Self.expectToolchainSetUp(
            in: Self.job("build", in: ci), before: "run: make lint", label: "ci.yml build")
        try Self.expectToolchainSetUp(
            in: Self.job("ui-test", in: ci), before: "make test-ui RESULT_BUNDLE=",
            label: "ci.yml ui-test")
    }

    // MARK: - Contract: one shared macOS toolchain setup

    /// Xcode selection, the toolchain probe, the XcodeGen install, and the SPM cache were
    /// copied, in varying combinations, into seven jobs across five workflows, so a pin bump
    /// or a fix to the probe had to land in every copy and could drift between lanes. They now live in one composite
    /// action. This keeps copies from creeping back, and keeps the action ahead of the first
    /// build in every job that builds.
    @Test func macOSToolchainSetupLivesInOneCompositeAction() throws {
        for (name, workflow) in try Self.workflows() {
            for inlined in [
                "maxim-lobanov/setup-xcode@", "install-xcodegen.sh", "org.swift.swiftpm",
                "xcode-select -p",
            ] {
                #expect(
                    !workflow.contains(inlined),
                    "\(name) must use the shared toolchain action instead of inlining `\(inlined)`")
            }
        }

        // ci.yml and release.yml jobs are covered by the two toolchain-logging contracts.
        try Self.expectToolchainSetUp(
            in: Self.job("archive", in: Self.appstore()), before: "run: xcodegen generate",
            label: "appstore.yml archive")
        try Self.expectToolchainSetUp(
            in: Self.job("focused", in: Self.sanitizers()), before: "make ${{ matrix.target }}",
            label: "sanitizers.yml focused")
        let preview = try Self.job("compatibility", in: Self.xcode27Preview())
        try Self.expectToolchainSetUp(
            in: preview, before: "run: make lint", label: "xcode-27-preview.yml compatibility")
        // That image's default Xcode is the preview under test; latest-stable would skip it.
        #expect(preview.contains(#"select-xcode: "false""#))

        // Every other building job omits `select-xcode`. The default and the step it gates are
        // what keep those jobs on the latest stable Xcode, so pin them, not only the override.
        let action = try Self.toolchainAction()
        #expect(
            try Self.toolchainInputDefault("select-xcode") == #""true""#,
            "jobs that omit select-xcode must keep selecting the latest stable Xcode")
        #expect(action.contains("if: inputs.select-xcode == 'true'"))
        #expect(action.contains("xcode-version: latest-stable"))
    }

    /// Dependabot's github-actions updater reads only `.github/workflows` and a root
    /// `action.yml` for `directory: /`, so the pins inside a local composite action are
    /// invisible to it unless that directory is listed. When the setup-xcode and cache pins
    /// moved out of the workflows, they would otherwise have stopped receiving updates, with
    /// nothing failing.
    @Test func dependabotWatchesTheCompositeActionPins() throws {
        let dependabot = try Self.text(".github", "dependabot.yml")
        let entry = try #require(dependabot.range(of: "- package-ecosystem: github-actions"))
        let next = dependabot.range(
            of: "- package-ecosystem:", range: entry.upperBound..<dependabot.endIndex)
        let actions = String(
            dependabot[entry.lowerBound..<(next?.lowerBound ?? dependabot.endIndex)])
        #expect(actions.contains("\n    directories:\n"))
        #expect(actions.contains("\n      - /\n"), "the workflows directory must stay covered")
        #expect(
            actions.contains("\n      - /.github/actions/*\n"),
            "local composite actions must be covered, or their pins stop being updated")
        // Matched as a key at entry indentation: the explanatory comment names `directory: /`.
        #expect(
            !actions.contains("\n    directory:"),
            "`directory` and `directories` cannot be combined")
        #expect(try !Self.compositeActions().isEmpty)
    }

    // MARK: - Contract: certify the Tahoe floor explicitly

    @Test func ciCertifiesTahoeAcrossBuildAndUIJobs() throws {
        let ci = try Self.ci()
        let buildJob = try Self.job("build", in: ci)
        let uiJob = try Self.job("ui-test", in: ci)
        let tourJob = try Self.job("visual-tour", in: ci)

        for (name, job) in [("build", buildJob), ("UI", uiJob), ("visual tour", tourJob)] {
            #expect(job.contains("runs-on: macos-26"), "\(name) job must exercise Tahoe")
            #expect(!job.contains("macos-14"), "\(name) job must not run below the floor")
            // A skipped matrix job reports its unexpanded name and never satisfies the
            // required check, so the gated jobs carry literal names.
            #expect(!job.contains("strategy:"), "\(name) job must not use a matrix")
            #expect(!job.contains("${{ matrix"), "\(name) check name must be literal")
        }

        #expect(!ci.contains("runs-on: macos-latest"))
        // The release workflow builds the artifact users install. It must not run on a
        // moving image either: the toolchain of a shipped DMG would then change with no
        // commit, no pull request, and no review.
        let release = try Self.release()
        #expect(
            !release.contains("runs-on: macos-latest"),
            "the release workflow must run on an explicit, certified image")
        #expect(
            release.contains("runs-on: macos-26"),
            "the release workflow must run on an image the CI matrix certifies")
        for macJob in ["candidate", "candidate-qa", "published-qa"] {
            #expect(
                try Self.job(macJob, in: release).contains("runs-on: macos-26"),
                "release.yml \(macJob) must run on certified macos-26")
        }
        for linuxJob in ["verify", "publish", "distribute"] {
            #expect(
                try Self.job(linuxJob, in: release).contains("runs-on: ubuntu-latest"),
                "release.yml \(linuxJob) uses no Apple tooling and must run on ubuntu-latest")
        }
        #expect(buildJob.contains("make test-ci-coverage"))
        #expect(buildJob.contains(#"COVERAGE_PLATFORM="tahoe""#))
        #expect(buildJob.contains("fetch-depth: 0"))
        #expect(buildJob.contains("make perf"))
        #expect(buildJob.contains("make test-goldens"))
        #expect(buildJob.contains("make test-goldens GOLDEN_MODE=strict"))
        // Only the strict golden step uses the baseline's Xcode build.
        #expect(!buildJob.contains("xcode-version:"))
        #expect(buildJob.contains(#"["pinnedImage"]["xcodeBuild"]"#))
        #expect(buildJob.contains(#"DEVELOPER_DIR="${GOLDEN_DEVELOPER_DIR:-${DEVELOPER_DIR}}""#))
        #expect(uiJob.contains("make test-ui RESULT_BUNDLE="))
        #expect(!uiJob.contains("make test-visual"), "the tour runs in its own job")
        #expect(tourJob.contains("make test-visual"))

        // Artifact names carry the runtime so another OS can upload beside them.
        for artifact in [
            "xcresults", "launch-gallery", "golden-diffs", "ui-test-xcresult",
            "screenshot-tour", "screenshot-tour-xcresult",
        ] {
            #expect(
                ci.contains("name: \(artifact)-tahoe-26"), "\(artifact) must name its runtime")
        }

        let doc = try Self.releasingDoc()
        for term in ["Tahoe", "macos-26"] {
            #expect(doc.contains(term), "RELEASING.md must document \(term)")
        }
    }

    // MARK: - Contract: the deployment floor runs its own fallbacks

    /// Every other macOS gate runs on Tahoe, so without this job the macOS 15 fallbacks
    /// would compile and never execute. On pull requests it runs only when macOS 15 fallback
    /// surfaces or build/CI definitions change, and every certification dispatch runs it.
    @Test func ciExecutesTheSequoiaFallbacksOnTheFloorRuntime() throws {
        let ci = try Self.ci()
        let sequoia = try Self.job("build-sequoia", in: ci)

        #expect(sequoia.contains("\n    name: Build & test · Sequoia 15\n"))
        #expect(sequoia.contains("\n    runs-on: macos-15\n"))
        #expect(sequoia.contains("\n    timeout-minutes:"), "a hung runner must not burn minutes")
        #expect(!sequoia.contains("strategy:"), "the check name must stay literal")
        let sequoiaCondition =
            "\n    if: ${{ !cancelled() && (github.event_name == 'workflow_dispatch'"
            + " || (github.event_name == 'pull_request' && needs.changes.outputs.sequoia != 'false')) }}\n"
        #expect(
            sequoia.contains(sequoiaCondition),
            "the Sequoia job must run on manual dispatch and macOS 15 fallback PRs")
        #expect(sequoia.contains("needs: changes"))
        #expect(sequoia.contains(Self.toolchainActionReference))
        #expect(sequoia.contains("spm-cache-prefix: macos-15"))
        #expect(sequoia.contains("make test SCHEME=VitrineHostedProbe RESULT_BUNDLE="))
        #expect(sequoia.contains(#"TEST_ONLY=""#), "the job runs the fallback suites, not all")
        for heavy in ["make test-ui", "make test-visual", "make test-goldens", "make perf"] {
            #expect(!sequoia.contains(heavy), "the Sequoia job stays a minimal check: \(heavy)")
        }
        #expect(sequoia.contains("name: xcresults-sequoia-15"))

        // Every source file with a runtime macOS availability guard must trigger Sequoia in
        // classify-ci-changes.sh so new macOS 15 fallbacks never bypass the floor check.
        let classifier = try Self.text("scripts", "classify-ci-changes.sh")
        let resolvedRoot = Self.repositoryRoot.resolvingSymlinksInPath().path + "/"
        for root in [
            "Vitrine", "VitrineDomain", "VitrineRendering", "VitrineCLI", "VitrineMenuBarHelper",
        ] {
            let rootURL = Self.url(root)
            guard
                let enumerator = FileManager.default.enumerator(
                    at: rootURL, includingPropertiesForKeys: [.isRegularFileKey])
            else { continue }
            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                let source = try String(contentsOf: fileURL, encoding: .utf8)
                guard
                    source.contains("#available(macOS") || source.contains("@available(macOS")
                else { continue }
                let resolvedPath = fileURL.resolvingSymlinksInPath().path
                let relative =
                    resolvedPath.hasPrefix(resolvedRoot)
                    ? String(resolvedPath.dropFirst(resolvedRoot.count))
                    : resolvedPath
                #expect(
                    classifier.contains(relative),
                    "\(relative) uses a macOS availability check and must be listed in classify-ci-changes.sh's Sequoia triggers"
                )
            }
        }
    }

    // MARK: - Contract: tiered pull-request gating keeps macOS lean while dispatch stays full

    @Test func documentationOnlyPullRequestsKeepTheContractsAndSkipTheAppGates() throws {
        let ci = try Self.ci()
        let changes = try Self.job("changes", in: ci)
        #expect(changes.contains("if: github.event_name == 'pull_request'"))
        #expect(changes.contains("--event pull_request --base HEAD^1"))
        #expect(changes.contains("fetch-depth: 2"))
        for output in ["app", "site", "repo_tests_only", "ui_tests_only", "sequoia"] {
            #expect(changes.contains("\(output): ${{ steps.classify.outputs.\(output) }}"))
        }
        #expect(!ci.contains("\n  docs-checks:"), "redundant docs-checks job must stay removed")
        #expect(!ci.contains("\n  reuse:"), "unused reuse job must stay removed")

        let manualOnly =
            "\n    if: ${{ !cancelled() && github.event_name == 'workflow_dispatch' }}\n"
        let buildCondition =
            "\n    if: ${{ !cancelled() && (github.event_name == 'workflow_dispatch'"
            + " || (github.event_name == 'pull_request' && needs.changes.outputs.app != 'false')) }}\n"
        let build = try Self.job("build", in: ci)
        #expect(build.contains("needs: changes"))
        #expect(
            build.contains(buildCondition),
            "build must run only on code-changing PRs and manual dispatch")
        #expect(build.contains("make test-repository"))
        #expect(build.contains("make build-ui-tests"))
        #expect(build.contains("make lint-swift"))
        for name in ["ui-test", "visual-tour"] {
            let job = try Self.job(name, in: ci)
            #expect(job.contains(manualOnly), "\(name) must run only on manual dispatch")
        }

        let checks = try Self.job("checks", in: ci)
        #expect(checks.contains("make -j4 lint-scripts"))
        #expect(checks.contains("steps.classify.outputs.site != 'false'"))

        let make = try Self.makefile()
        let lintScripts = try Self.lintScriptTargets(in: make)
        #expect(lintScripts.contains("ci-changes-check"))
        #expect(make.contains("REPOSITORY_SCHEME := VitrineRepository"))
        #expect(make.contains("-scheme $(REPOSITORY_SCHEME)"))

        let project = try Self.text("project.yml")
        #expect(project.contains("  VitrineRepository:\n"))
    }

    /// Release builds feed the upcoming-feature check on certification dispatches; pull
    /// requests feed the same check from their single clean coverage build so PRs avoid a
    /// second cold build.
    @Test func releaseLogFeedsTheFeatureCheckAndCoverageBuildsApart() throws {
        let build = try Self.job("build", in: Self.ci())
        #expect(!build.contains("make build "), "no separate Debug build")
        let release = try #require(build.range(of: "make build-release"))
        let coverage = try #require(build.range(of: "make test-ci-coverage"))
        let features = try #require(build.range(of: "scripts/check-swift-features.mjs"))
        #expect(release.lowerBound < coverage.lowerBound)
        #expect(coverage.lowerBound < features.lowerBound)
        #expect(build.contains(#"2>&1 | tee "${RUNNER_TEMP}/build.log""#))
        #expect(build.contains(#"COVERAGE_DERIVED_DATA="${RUNNER_TEMP}/coverage-derived-data""#))
        #expect(
            try Self.makefile().contains(
                "ENABLE_APP_SANDBOX=NO $(XCODEBUILD_EXTRA_FLAGS)"))
    }

    // MARK: - Contract: the WebKit workflow follows the UI case it runs

    /// The controlled WebKit workflow runs on pull requests that change a listed path. It
    /// lists the file holding the sign-in case it reruns in the Direct Download sandbox, not
    /// the smoke suite, which most pull requests edit.
    @Test func webCaptureRunsWhenTheFileHoldingItsSignInCaseChanges() throws {
        let workflow = try Self.text(".github", "workflows", "web-capture.yml")
        let selection = try #require(
            workflow.firstMatch(of: /-only-testing:VitrineUITests\/(\w+)\/(\w+)/),
            "the Direct Download step must select one UI case")
        let (testClass, test) = (String(selection.output.1), String(selection.output.2))
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.url("UITests").path)
            .filter { $0.hasSuffix(".swift") }
        let owner = try #require(
            try files.first {
                try Self.text("UITests", $0).contains("class \(testClass): XCTestCase")
            }, "no UITests file declares \(testClass)")
        #expect(try Self.text("UITests", owner).contains("func \(test)()"))
        #expect(workflow.contains("workflow_dispatch:"))
        #expect(!workflow.contains("\n  pull_request:"))
        #expect(!workflow.contains("UITests/VitrineUITests.swift"))
        #expect(
            try Self.text("scripts", "test-web-capture.py").contains("\"\(testClass)/\(test)()\""),
            "the receipt check must expect the same case")
    }

    // MARK: - Contract: pushes to main skip macOS and releases certify via workflow_dispatch

    @Test func releaseGateDocumentsManualDispatchRecovery() throws {
        let doc = try Self.releasingDoc()
        #expect(doc.contains("gh workflow run ci.yml --ref"))
        #expect(
            try Self.job("verify", in: Self.release()).contains(
                "gh workflow run ci.yml --ref ${GITHUB_REF_NAME}"),
            "the release gate must say how to recover a commit without certification checks")
    }

    // MARK: - Contract: fast local tests and explicit CI coverage

    @Test func unitTestLanesSeparateFastFeedbackFromCoverageCollection() throws {
        let make = try Self.makefile()
        let project = try Self.text("project.yml")
        let testMarker = try #require(make.range(of: "\ntest: project"))
        let coverageMarker = try #require(make.range(of: "\ntest-coverage: project"))
        let uiMarker = try #require(make.range(of: "\n## build-ui-tests:"))
        let fastLane = String(make[testMarker.lowerBound..<coverageMarker.lowerBound])
        let coverageLane = String(make[coverageMarker.lowerBound..<uiMarker.lowerBound])

        #expect(fastLane.contains("-enableCodeCoverage NO"))
        #expect(coverageLane.contains("-enableCodeCoverage YES"))
        #expect(coverageLane.contains("CODE_SIGN_ENTITLEMENTS= ENABLE_APP_SANDBOX=NO"))
        #expect(fastLane.contains("$(RESULT_BUNDLE_FLAG)"))
        #expect(coverageLane.contains(#"-resultBundlePath "$(COVERAGE_RESULT_BUNDLE)""#))
        #expect(coverageLane.contains("scripts/check-coverage.py"))
        #expect(coverageLane.contains("--baseline \"$(COVERAGE_BASELINE)\""))
        #expect(coverageLane.contains("$(COVERAGE_BASE_REF_FLAG)"))
        #expect(make.contains(#"if [ "$$major" -ge 26 ]; then echo tahoe"#))
        #expect(project.contains("gatherCoverageData: false"))

        let releasing = try Self.releasingDoc()
        let releasingProse = releasing.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(
            releasingProse.contains("without code-signing entitlements or App Sandbox only"))
        #expect(releasingProse.contains("do not change `project.yml`"))

        let ci = try Self.ci()
        #expect(ci.contains("make test-ci-coverage"))
        #expect(ci.contains("github.event.pull_request.base.sha"))
        #expect(ci.contains("github.event.before"))
        #expect(ci.contains("COVERAGE_BASE_REF=\"$change_base\""))
        #expect(ci.contains("git rev-parse --verify"))
        // The build gate runs the coverage lane, never the uninstrumented fast lane.
        #expect(!(try Self.job("build", in: ci)).contains("make test RESULT_BUNDLE="))
        #expect(ci.contains("xcrun xccov view --report --only-targets"))
        #expect(!ci.contains("xccov could not read the result bundle"))

        let guardScript = try Self.coverageGuard()
        for requirement in [
            "PRODUCTION_TARGETS",
            "--report",
            "--archive",
            "minimum-diff-coverage",
            "maximum-overall-drop-points",
            "NONVISUAL_WEB_FILES",
        ] {
            #expect(guardScript.contains(requirement))
        }
        // The parser and the data-only exemption rules are covered by the guard's self-test,
        // which runs under `make lint-scripts` (and `make lint`).
        let lintScripts = try Self.lintScriptTargets(in: make)
        #expect(
            lintScripts.contains("coverage-check"),
            "make lint-scripts must run the coverage guard's self-test")
        #expect(make.contains("coverage-check:\n\tpython3 scripts/check-coverage.py --self-test"))
        // The resolved compiler flags in the build log decide whether MemberImportVisibility
        // is on; ci.yml keeps that log and runs the guard over it, and lint runs its self-test.
        #expect(ci.contains(#"| tee "${RUNNER_TEMP}/build.log""#))
        #expect(
            ci.contains(#"run: node scripts/check-swift-features.mjs "${RUNNER_TEMP}/build.log""#)
        )
        #expect(lintScripts.contains("swift-features-check"))
        #expect(
            make.contains(
                "swift-features-check:\n\tnode scripts/check-swift-features.mjs --self-test"))
        let baseline = try Self.text("scripts", "coverage-baselines", "tahoe.json")
        #expect(baseline.contains(#""schemaVersion": 1"#))
        #expect(baseline.contains(#""productionLineCoverage""#))
        #expect(baseline.contains(#""sourceRevision""#))
    }

    @Test func swiftWarningsFailEveryAppOwnedTargetBuild() throws {
        let project = try Self.text("project.yml")
        #expect(project.contains("SWIFT_TREAT_WARNINGS_AS_ERRORS: YES"))
    }

    // MARK: - Contract: cache SPM dependencies where safe

    @Test func ciCachesSwiftPackageManagerDependencies() throws {
        let action = try Self.toolchainAction()
        #expect(action.contains("actions/cache@"), "CI must cache something (SPM)")
        #expect(
            action.contains("org.swift.swiftpm"),
            "CI must cache the Swift Package Manager cache directory")
        // Keyed on project.yml — the dependency source of truth (the resolved project
        // is generated, not committed).
        #expect(
            action.contains("hashFiles('project.yml')"),
            "The SPM cache key must be bound to project.yml")
        #expect(
            action.contains("if: inputs.spm-cache == 'true'"),
            "each job must opt in to the cache, so the signed build can stay cold")
        #expect(
            try Self.toolchainInputDefault("spm-cache") == #""false""#,
            "a job that omits spm-cache must not restore a cache")

        let ci = try Self.ci()
        for name in ["build", "ui-test", "visual-tour"] {
            let job = try Self.job(name, in: ci)
            #expect(
                job.contains(#"spm-cache: "true""#), "ci.yml \(name) must restore the SPM cache")
            // Per runner label, so OS rows never share a cache.
            #expect(job.contains("spm-cache-prefix: macos-26"))
        }
    }

    @Test func workflowsVerifyPinnedXcodeGenAndWatchExternalPins() throws {
        let version = try Self.text("scripts", "xcodegen-version.env")
        let installer = try Self.text("scripts", "install-xcodegen.sh")
        let verifier = try Self.text("scripts", "verify-xcodegen-version.sh")
        #expect(version.contains("XCODEGEN_VERSION=\""))
        #expect(version.contains("XCODEGEN_ARCHIVE_SHA256=\""))
        #expect(installer.contains("releases/download/${XCODEGEN_VERSION}/xcodegen.zip"))
        #expect(installer.contains("XCODEGEN_ARCHIVE_SHA256"))
        #expect(installer.contains("GITHUB_PATH"))
        #expect(verifier.contains("xcodegen-version.env"))
        #expect(verifier.contains(#"[ "$actual" != "$XCODEGEN_VERSION" ]"#))
        #expect(try Self.makefile().contains(#"verify-xcodegen-version.sh "$(XCODEGEN)""#))
        #expect(try Self.toolchainAction().contains("./scripts/install-xcodegen.sh"))
        for workflow in try [
            Self.ci(), Self.release(), Self.appstore(), Self.sanitizers(), Self.xcode27Preview(),
        ] {
            #expect(workflow.contains(Self.toolchainActionReference))
            #expect(!workflow.contains("brew install xcodegen"))
        }
        let freshness = try Self.freshness()
        #expect(freshness.contains("schedule:"))
        #expect(freshness.contains("./scripts/check-dependency-freshness.sh"))

        // Every external dependency needs a watcher. The two SwiftPM packages are pinned
        // in project.yml and the generated project (with its resolved graph) is ignored,
        // so Dependabot cannot see them: without this check they could sit unchanged
        // through a security advisory with nothing raising a hand.
        let checker = try Self.text("scripts", "check-dependency-freshness.sh")
        #expect(checker.contains("check_ghostty_vt"))
        #expect(checker.contains("check_tag KeyboardShortcuts"))
        // A version-behind pin warns; only bytes changing under the pinned version fail.
        #expect(
            checker.contains("note_drift"),
            "drift must be reported as a warning rather than a recurring red scheduled run")
        #expect(
            checker.contains("checksum differs from its published release asset"),
            "a checksum mismatch at the pinned version must stay fatal")

        // The tamper check must read the *pinned* release, not whatever is newest, and it
        // must run before drift can return. Making drift a warning means a pin may sit
        // behind indefinitely, so a checksum check that only ran while the pin was current
        // would be a check that switches itself off and stays off.
        #expect(
            checker.contains("releases/tags/${tag}"),
            "the digest must come from the pinned release, not the latest one")
        let checkPinStart = try #require(checker.range(of: "check_pin() {"))
        let checkPinBody = String(checker[checkPinStart.upperBound...])
        let digestCheck = try #require(checkPinBody.range(of: "checksum differs"))
        let driftReport = try #require(checkPinBody.range(of: "note_drift"))
        #expect(
            digestCheck.lowerBound < driftReport.lowerBound,
            "the checksum must be verified before drift can return early")
    }

    @Test func failureDiagnosticsRequireGeneratedProject() throws {
        let ci = try Self.ci()
        #expect(
            ci.contains(
                "if: failure() && hashFiles('Vitrine.xcodeproj/project.pbxproj') != ''"))
    }

    /// The inventory contract is "every release publishes an SPDX file produced by a
    /// SHA-pinned generator at a pinned Syft version" — not one specific commit or
    /// version. `thirdPartyActionsArePinnedToCommitSHAs` already proves the pin is a
    /// commit SHA, so repeating the digest here only broke both build lanes whenever
    /// Dependabot bumped the action.
    @Test func releasePublishesPinnedSpdxInventory() throws {
        let release = try Self.release()
        #expect(release.contains("anchore/sbom-action@"))
        #expect(
            release.contains(try Regex(#"syft-version: v[0-9]+\.[0-9]+\.[0-9]+"#)),
            "The SBOM generator must pin an exact Syft version")
        #expect(release.contains("dist/*.spdx.json"))
    }

    @Test func releaseStagesPrivateMaterialWithRestrictivePermissions() throws {
        let release = try Self.release()
        #expect(release.components(separatedBy: "umask 077").count - 1 >= 2)
    }

    // MARK: - Contract: upload .xcresult bundles / test logs on failure

    @Test func ciUploadsXcresultBundlesOnFailure() throws {
        let ci = try Self.ci()
        // The build/test steps must request an .xcresult bundle…
        #expect(
            ci.contains("RESULT_BUNDLE="),
            "CI must direct an .xcresult bundle via RESULT_BUNDLE")
        // …and there must be a failure-gated upload of it.
        #expect(ci.contains("actions/upload-artifact@"))
        #expect(
            ci.contains(".xcresult"),
            "CI must reference the .xcresult bundles it uploads")

        // The xcresult upload step must be conditioned on failure. Locate the upload
        // step named `xcresults` and confirm an `if: failure()` precedes it within the
        // same step.
        let uploadName = try #require(ci.range(of: "name: xcresults"))
        let preceding = String(ci[..<uploadName.lowerBound])
        #expect(
            preceding.contains("if: failure()"),
            "The .xcresult upload must be gated on failure")
    }

    /// The Makefile must honor `RESULT_BUNDLE` on the build/test/UI-test-build targets,
    /// since that is how CI captures the `.xcresult` bundles through the same `make`
    /// entrypoints the gate uses.
    @Test func makefileSupportsResultBundleCapture() throws {
        let make = try Self.makefile()
        #expect(
            make.contains("RESULT_BUNDLE_FLAG"),
            "Makefile must define a RESULT_BUNDLE flag for .xcresult capture")
        #expect(
            make.contains("-resultBundlePath"),
            "Makefile must pass -resultBundlePath to xcodebuild when RESULT_BUNDLE is set")
    }

    // MARK: - Contract: compile optimized Apple-silicon builds before packaging

    @Test func ciAndReleaseCompileAnOptimizedAppleSiliconBuild() throws {
        let make = try Self.makefile()
        let releaseMarker = try #require(make.range(of: "\nbuild-release: project"))
        let cliMarker = try #require(make.range(of: "\n## cli:"))
        let lane = String(make[releaseMarker.lowerBound..<cliMarker.lowerBound])
        for required in [
            "-configuration Release",
            "generic/platform=macOS",
            "ONLY_ACTIVE_ARCH=NO",
            "ARCHS=arm64",
            "$(RESULT_BUNDLE_FLAG)",
        ] {
            #expect(lane.contains(required), "Release lane must contain \(required)")
        }
        #expect(!lane.contains("x86_64"), "Release lane must not build for Intel")

        // CI compiles it on every commit. The release gate does not compile again: it
        // requires this job's check runs on the tagged commit (see
        // `releaseGateRequiresTheTaggedCommitsCI`).
        let ci = try Self.ci()
        #expect(
            ci.contains("make build-release RESULT_BUNDLE="),
            "CI must compile the optimized app")
        #expect(
            ci.contains("build-release.xcresult"),
            "CI must retain optimized-build diagnostics")
    }

    // MARK: - Contract: compile UI tests once in the executing job

    @Test func ciCompilesUITestsThroughTheExecutingPlatformJob() throws {
        let ci = try Self.ci()
        let uiJobMarker = try #require(ci.range(of: "\n  ui-test:"))
        let uiJob = String(ci[uiJobMarker.lowerBound...])
        #expect(ci.contains("pull_request"))
        #expect(uiJob.contains("make test-ui"))
        // build-ui-tests runs only on UITests-only PRs (where ui-test does not run).
        let buildJob = try Self.job("build", in: ci)
        #expect(buildJob.contains("needs.changes.outputs.ui_tests_only == 'true'"))
        #expect(buildJob.contains("make build-ui-tests"))
        #expect(!uiJob.contains("make build-ui-tests"))
        let make = try Self.makefile()
        let start = try #require(make.range(of: "\ntest-ui: project"))
        let end = try #require(
            make.range(of: "\n## test-visual:", range: start.upperBound..<make.endIndex))
        let lane = String(make[start.lowerBound..<end.lowerBound])
        #expect(lane.contains("$(XCODEBUILD)"))
        #expect(lane.contains(" test"), "The UI lane must build and test, not run a stale binary")
        #expect(!lane.contains("test-without-building"))
    }

    // MARK: - Contract: heavy lanes run on demand without a daily cron schedule

    /// Heavy macOS lanes run on manual `workflow_dispatch` rather than a daily cron schedule,
    /// so CI stays read-only and no orphaned nightly-report workflow runs on every completion.
    @Test func ciRunsOnDemandWithoutDailyCronSchedule() throws {
        let ci = try Self.ci()
        #expect(!ci.contains("\n  schedule:"), "CI must not declare a cron schedule trigger")
        #expect(ci.contains("\n  workflow_dispatch:"), "CI must support manual dispatch")
        #expect(!ci.contains("issues: write"), "CI itself stays read-only")
        let nightlyReport = Self.repositoryRoot
            .appendingPathComponent(".github/workflows/nightly-report.yml")
        #expect(
            !FileManager.default.fileExists(atPath: nightlyReport.path),
            "nightly-report.yml must not linger once ci.yml has no schedule trigger")
    }

    // MARK: - Contract: UI tests and visual tour run full suites on certification dispatch

    @Test func uiTestsAndVisualTourRunFullSuitesOnManualDispatch() throws {
        let ci = try Self.ci()
        let manualOnly =
            "\n    if: ${{ !cancelled() && github.event_name == 'workflow_dispatch' }}\n"
        let ui = try Self.job("ui-test", in: ci)
        #expect(ui.contains(manualOnly))
        #expect(ui.contains("make test-ui RESULT_BUNDLE="))

        let tour = try Self.job("visual-tour", in: ci)
        #expect(tour.contains(manualOnly))
        #expect(tour.contains("make test-visual"))

        let make = try Self.makefile()
        #expect(make.contains("$(foreach t,$(TEST_UI_ONLY),'-only-testing:VitrineUITests/$(t)')"))
        #expect(make.contains("$(TEST_UI_ONLY_FLAGS) test"))
    }

    @Test func xcode27PreviewIsManualAndNeverARequiredRuntimeClaim() throws {
        let workflow = try Self.xcode27Preview()
        #expect(workflow.contains("runs-on: xcode-27"))
        #expect(!workflow.contains("\n  schedule:"))
        #expect(workflow.contains("workflow_dispatch:"))
        #expect(!workflow.contains("\n  pull_request:"))
        #expect(!workflow.contains("\n  push:"))
        for command in ["make lint", "make build", "make test"] {
            #expect(workflow.contains(command))
        }
        #expect(!workflow.contains("make test-ui"))
        #expect(workflow.contains("not macOS 27 runtime certification"))

        let doc = try Self.releasingDoc()
        #expect(doc.contains("**Xcode 27 preview**"))
        #expect(doc.contains("not a claim of macOS 27 runtime support"))

        // GitHub moved the preview image from a macOS 26 host to a macOS 27 one while three
        // files still named the old host. Each run's summary records the exact host, so the
        // prose describing the lane must not pin one.
        let pinnedHost = try Regex(#"macOS \d+ host"#)
        for (name, text) in try [
            ("xcode-27-preview.yml", workflow), ("RELEASING.md", doc),
            ("ARCHITECTURE.md", Self.text("docs", "ARCHITECTURE.md")),
        ] {
            #expect(
                text.firstMatch(of: pinnedHost) == nil,
                "\(name) must not name the preview image's host macOS")
        }
    }

    /// The preview image cannot compile Vision's on-device text-recognition model, so its
    /// unit gate skips exactly those cases and runs them apart, warning without failing the
    /// job. Each skipped identifier must name a real recognition test, so a rename cannot
    /// turn the skip into a no-op or hide anything else.
    @Test func xcode27PreviewSetsAsideOnlyTheOnDeviceRecognitionCases() throws {
        let workflow = try Self.xcode27Preview()
        let gateStart = try #require(workflow.range(of: "      - name: Unit tests\n"))
        let asideStart = try #require(
            workflow.range(of: "      - name: On-device text recognition (informational)\n"))
        let gate = String(workflow[gateStart.lowerBound..<asideStart.lowerBound])
        let aside = String(workflow[asideStart.lowerBound...])
        func cases(_ text: String) throws -> [String] {
            try text.matches(of: Regex(#"VitrineTests/\w+/\w+\(\)"#)).map {
                String(text[$0.range])
            }
        }

        let skipped = try cases(gate)
        #expect(skipped.count == 4)
        #expect(try cases(aside) == skipped, "the informational step runs what the gate skips")
        #expect(gate.contains(#"make test TEST_SKIP="${TEST_SKIP}""#))
        #expect(aside.contains("continue-on-error: true"))
        #expect(aside.contains(#"make test TEST_ONLY="${TEST_ONLY}""#))
        for identifier in skipped {
            let parts = identifier.split(separator: "/").map(String.init)
            let source = try Self.text("Tests", "\(parts[1]).swift")
            #expect(source.contains("struct \(parts[1])"), "\(identifier) names no suite")
            let test = parts[2].dropLast(2)
            #expect(source.contains("@Test func \(test)("), "\(identifier) names no test")
            #expect(source.contains("ImageTextExtractor."), "\(identifier) must exercise OCR")
        }

        let make = try Self.makefile()
        #expect(make.contains("$(foreach t,$(TEST_SKIP),'-skip-testing:$(t)')"))
        #expect(make.contains("$(TEST_SELECTION_FLAGS) test"))
        #expect(try Self.releasingDoc().contains("on-device text-recognition model"))
    }

    @Test func sanitizersAreFocusedWeeklyManualEarlyWarnings() throws {
        let workflow = try Self.sanitizers()
        let make = try Self.makefile()
        let doc = try Self.releasingDoc()
        let sanitizerStart = try #require(make.range(of: "\n# Sanitizers intentionally"))
        let uiStart = try #require(make.range(of: "\n## build-ui-tests:"))
        let sanitizerLanes = String(make[sanitizerStart.lowerBound..<uiStart.lowerBound])

        #expect(!workflow.contains("\n  schedule:"))
        #expect(workflow.contains("workflow_dispatch:"))
        #expect(!workflow.contains("\n  pull_request:"))
        #expect(!workflow.contains("\n  push:"))
        #expect(workflow.contains("make ${{ matrix.target }}"))
        #expect(workflow.contains("target: test-asan"))
        #expect(workflow.contains("target: test-tsan"))
        #expect(workflow.contains("if: always()"))
        #expect(workflow.contains(".xcresult"))

        #expect(make.contains("test-asan: project"))
        #expect(make.contains("-enableAddressSanitizer YES"))
        #expect(make.contains("test-tsan: project"))
        #expect(make.contains("-enableThreadSanitizer YES"))
        // Selection and execution expectations come from one manifest, not a second
        // copy of display names. The Python self-test exercises fail-closed behavior.
        for lane in ["asan", "tsan"] {
            #expect(sanitizerLanes.contains("--lane \(lane) --print-selection"))
            #expect(sanitizerLanes.contains("--lane \(lane) --result-bundle"))
        }
        let suites = try Self.text("scripts", "sanitizer-suites.json")
        #expect(suites.contains("VitrineDomainTests/TerminalGridTests"))
        #expect(!suites.contains("VitrineTests/TerminalGridTests"))
        #expect(!suites.contains("VitrineUITests/"))
        #expect(make.contains("sanitizer-check"))

        #expect(doc.contains("make test-asan"))
        #expect(doc.contains("make test-tsan"))
        #expect(doc.contains("non-required"))
    }

    // MARK: - Contract: single-step tag release is fail-closed across every gate

    /// Pushing a stable annotated tag must gate packaging on the tagged commit's green
    /// CI, build and upload a signed candidate, verify it on a fresh runner (`candidate-qa`),
    /// publish the immutable GitHub release only after `candidate-qa` succeeds, and re-verify
    /// the published DMG (`published-qa`) before downstream distribution moves.
    @Test func releaseRefusesToPublishWhenAnyGateFails() throws {
        let release = try Self.release()

        #expect(
            !release.contains("workflow_dispatch:"),
            "release.yml must publish on tag push without a separate manual promotion dispatch")

        // The verify job requires the commit's CI, which runs every gate check
        // (`releaseGateRequiresTheTaggedCommitsCI` pins which ones).
        #expect(
            try Self.job("verify", in: release).contains("scripts/verify-commit-ci.py"),
            "the release gate must require the tagged commit's CI")

        // The candidate build depends on the verify gate.
        #expect(
            try Self.job("candidate", in: release).contains("needs: verify"),
            "the candidate job must depend on the verify gate so a failure blocks packaging")

        let candidateMarker = try #require(
            release.range(of: "\n  candidate:"),
            "release.yml must declare a candidate build job")
        let candidateQAMarker = try #require(
            release.range(of: "\n  candidate-qa:"),
            "release.yml must declare an independent candidate QA job")
        let publishMarker = try #require(
            release.range(of: "\n  publish:"),
            "release.yml must declare a publish job")
        let candidate = String(release[candidateMarker.lowerBound..<candidateQAMarker.lowerBound])
        let candidateQA = String(release[candidateQAMarker.lowerBound..<publishMarker.lowerBound])
        let publish = try Self.job("publish", in: release)
        #expect(
            candidate.contains("build-dmg.sh")
                && candidate.contains("Upload signed release candidate")
                && !candidate.contains("action-gh-release"),
            "candidate must build and upload the signed artifact without publishing directly")
        #expect(
            candidateQA.contains("needs: candidate")
                && candidateQA.contains("gh run download \"${GITHUB_RUN_ID}\"")
                && candidateQA.contains("./scripts/qa-release.sh"),
            "the uploaded candidate must pass QA on a fresh runner before publication")
        #expect(
            publish.contains("needs: [candidate, candidate-qa]")
                && publish.contains("gh release view \"${GITHUB_REF_NAME}\"")
                && publish.contains("Require distribution secrets before publication")
                && publish.contains("action-gh-release"),
            "immutable publication must depend on candidate-qa and guard secrets and existing releases"
        )

        // Gate, candidate, candidate-qa, and publish remain visibly ordered.
        let verifyMarker = try #require(release.range(of: "\n  verify:"))
        #expect(
            verifyMarker.lowerBound < candidateMarker.lowerBound
                && candidateMarker.lowerBound < candidateQAMarker.lowerBound
                && candidateQAMarker.lowerBound < publishMarker.lowerBound,
            "verify must precede candidate, candidate-qa, and publish")
    }

    @Test func releaseVerifiesCandidateAndPublishedArtifactInOrder() throws {
        let release = try Self.release()

        let publish = try Self.job("publish", in: release)
        let publishedQA = try Self.job("published-qa", in: release)
        let distribute = try Self.job("distribute", in: release)

        #expect(
            publish.contains("EXPECTED_SHA256: ${{ needs.candidate.outputs.sha256 }}")
                && publish.contains("gh run download \"${GITHUB_RUN_ID}\""),
            "publish must download the current run's candidate and verify its SHA-256")
        #expect(
            publishedQA.contains("needs: [candidate, publish]")
                && publishedQA.contains("EXPECTED_SHA256: ${{ needs.candidate.outputs.sha256 }}")
                && publishedQA.contains("./scripts/qa-release.sh"),
            "published-qa must re-download and QA the public DMG against the built SHA-256")
        #expect(
            distribute.contains("needs: [candidate, published-qa]")
                && distribute.contains("CASK_SHA256: ${{ needs.candidate.outputs.sha256 }}"),
            "distribution must run only after published-qa accepts the exact built DMG")

        let candidateQA = try #require(release.range(of: "Run candidate release QA suite"))
        let publishStep = try #require(release.range(of: "Publish immutable GitHub release"))
        let publishedQAMarker = try #require(release.range(of: "QA published release artifact"))
        let distributeMarker = try #require(release.range(of: "\n  distribute:"))
        #expect(
            candidateQA.lowerBound < publishStep.lowerBound
                && publishStep.lowerBound < publishedQAMarker.lowerBound
                && publishedQAMarker.lowerBound < distributeMarker.lowerBound,
            "candidate QA must precede immutable publication, then published QA must precede distribution"
        )
    }

    // MARK: - Contract: a published release refreshes the marketing site

    /// The version bump is a script, and lint proves it still matches the files.
    ///
    /// The bump touches six files whose shapes drift independently of it. An anchored
    /// rewrite that stops matching would silently skip its file and leave the release
    /// inconsistent, so the script fails instead — and its self-test runs against the
    /// real files under `make lint`, which is what keeps that promise honest.
    @Test func theVersionBumpIsScriptedAndSelfTested() throws {
        let makefile = try Self.text("Makefile")
        #expect(
            makefile.contains("./scripts/bump-version.sh \"$(VERSION)\" \"$(BUILD)\""),
            "make bump must call the bump script")
        #expect(
            makefile.contains("./scripts/bump-version.sh --self-test"),
            "lint must run the bump script's self-test")

        // Every command target is phony. Without the declaration, a stray file named
        // `bump` makes `make bump` report "up to date" and skip the script entirely —
        // the kind of drift that happened here once already, when `bump-check` was
        // declared and `bump` was not.
        let phonyLine = try #require(
            makefile.split(separator: "\n").first { $0.hasPrefix(".PHONY:") },
            "the Makefile must declare its phony targets")
        let phonyTargets = Set(
            phonyLine.dropFirst(".PHONY:".count).split(separator: " ").map(String.init))
        #expect(phonyTargets.contains("bump"), "make bump must be declared .PHONY")
        #expect(phonyTargets.contains("bump-check"), "make bump-check must be declared .PHONY")

        let releasing = try Self.text("docs", "RELEASING.md")
        #expect(
            releasing.contains("make bump VERSION=x.y.z BUILD=n"),
            "the release checklist must name the bump command")
        #expect(
            releasing.contains("after the bump pull request merges"),
            "the checklist must keep the tag-after-merge callout")
    }

    /// The Python gate scripts are linted at a pinned ruff version with a committed rule
    /// selection, and npm audit findings are surfaced instead of silenced.
    ///
    /// Both ruff pins matter. Its default rule set grows between releases, and 0.16.7's
    /// defaults report issues on these scripts that the core selection does not, so an
    /// unpinned version or an implicit selection would change what CI enforces without any
    /// change in this repository. The shape of the pin is asserted, not its number, so a
    /// deliberate ruff upgrade does not also require editing this test.
    @Test func pythonScriptsAreLintedAndNpmAuditIsSurfaced() throws {
        let ci = try Self.ci()
        let pinnedRuff = try NSRegularExpression(
            pattern: #"pipx run ruff==[0-9]+\.[0-9]+\.[0-9]+ check scripts/"#)
        #expect(
            pinnedRuff.firstMatch(in: ci, range: NSRange(ci.startIndex..., in: ci)) != nil,
            "ci.yml must lint scripts/ with a pinned ruff version")

        let ruffConfig = try Self.text("ruff.toml")
        #expect(
            ruffConfig.contains("select = ["),
            "ruff.toml must select rules explicitly rather than inherit ruff's defaults")

        // The audit must not fail the job, and must tell an unreachable registry apart from
        // findings: `npm audit` exits non-zero for both. The exact non-blocking line is
        // asserted because a bare `|| true` would match any other step in the file.
        let nonBlockingAudit =
            #"npm audit --json > "$RUNNER_TEMP/npm-audit.json" 2>/dev/null || true"#
        let deploySite = try Self.deploySite()
        for (name, workflow) in [("ci.yml", ci), ("deploy-site.yml", deploySite)] {
            #expect(
                workflow.contains("name: Surface npm audit findings"),
                "\(name) must surface npm audit findings")
            #expect(workflow.contains(nonBlockingAudit), "\(name) must keep the audit non-blocking")
            #expect(
                workflow.contains("produced no report"),
                "\(name) must report a missing audit report separately from findings")
        }

        let dependabot = try Self.text(".github", "dependabot.yml")
        #expect(
            dependabot.contains("applies-to: version-updates"),
            "npm version updates must be grouped separately from security updates")
        #expect(
            dependabot.contains("applies-to: security-updates"),
            "npm security fixes must not wait behind an incompatible version bump in one group")
    }

    /// Both release gates and the site deploy read the version through one script.
    ///
    /// They used to carry their own `sed` expressions in two dialects: the release
    /// guard accepted `1.3.0-beta.1` while the site deploy matched nothing on it, so a
    /// prerelease version would have let the release proceed and failed the site build.
    /// `VersionParserConsolidationTests` rejects a new inline extraction; this pins the
    /// other half, that these three call sites still go through the script.
    @Test func releaseAndSiteReadTheVersionThroughOneScript() throws {
        let release = try Self.release()
        #expect(
            release.components(separatedBy: "./scripts/project-version.sh").count - 1 == 1,
            "the release version guard must call scripts/project-version.sh")

        // The site shows the newest public release, so main's unreleased bump never leaks.
        let site = try Self.text(".github", "workflows", "deploy-site.yml")
        let resolve = try #require(
            site.range(
                of: "../scripts/site-deploy-decision.sh --released-version >> \"$GITHUB_ENV\""))
        let validate = try #require(site.range(of: "run: npm test"))
        #expect(
            resolve.upperBound < validate.lowerBound,
            "the site build must take its version from the newest public release")

        let makefile = try Self.text("Makefile")
        #expect(
            makefile.contains("./scripts/project-version.sh --self-test"),
            "lint must run the version parser's self-test")
    }

    @Test func releaseRefreshesTheMarketingSiteAfterPublishing() throws {
        let release = try Self.release()
        let deploySite = try Self.deploySite()
        let doc = try Self.releasingDoc()
        let normalizedDoc = doc.replacingOccurrences(of: "\n", with: " ")

        let jobMarker = try #require(
            release.range(of: "\n  deploy-site:"),
            "release.yml must declare a marketing-site deployment job")
        let job = String(release[jobMarker.lowerBound...])
        #expect(
            job.contains("needs: distribute"),
            "the marketing site must refresh only after published QA and distribution")
        #expect(
            job.contains("uses: ./.github/workflows/deploy-site.yml")
                && deploySite.contains("workflow_call:") && !deploySite.contains("release_ref"),
            "the release must refresh the site through the validated Cloudflare workflow")
        // The decision itself is exercised by `make site-deploy-check`; this pins the wiring.
        #expect(
            !deploySite.contains("\n  release:")
                && !deploySite.contains("paths:")
                && deploySite.contains("ref: main\n")
                && deploySite.contains(
                    "id: decide\n        env:\n          GH_TOKEN: ${{ github.token }}")
                && deploySite.contains("if: steps.decide.outputs.deploy == 'true'"),
            "every main push must re-decide, and production must deploy only main's tip"
        )
        #expect(
            deploySite.contains(
                "group: deploy-site-${{ github.ref_type == 'tag' && 'release' || 'main' }}"),
            "a pending push run must not cancel the release's site refresh")
        let make = try Self.makefile()
        let lintScripts = try Self.lintScriptTargets(in: make)
        #expect(
            lintScripts.contains("site-deploy-check"),
            "lint-scripts must run the website deploy decision's self-test")
        #expect(
            deploySite.contains("Cloudflare Pages secrets are required")
                && !deploySite.contains("secrets not configured; skipping site deployment"),
            "an eligible production deployment must fail closed when Cloudflare credentials are missing"
        )
        #expect(
            normalizedDoc.contains("GITHUB_TOKEN")
                && normalizedDoc.contains("does not emit another workflow run"),
            "the runbook must preserve why an explicit workflow call is required")
    }

    @Test func releasePublishesCuratedChangelogNotes() throws {
        let release = try Self.release()
        let doc = try Self.releasingDoc()

        #expect(
            release.contains("Prepare curated release notes")
                && release.contains("CHANGELOG.md > \"${NOTES_PATH}\"")
                && release.contains("body_path: dist/release-notes.md"),
            "the immutable GitHub release body must come from the reviewed changelog section"
        )
        #expect(
            !release.contains("generate_release_notes: true"),
            "automatic commit notes must not replace the curated changelog narrative")
        #expect(
            release.contains("[ ! -s \"${NOTES_PATH}\" ]")
                && release.contains("grep -q '^### '"),
            "release-note extraction must fail closed when the version section is empty")
        #expect(
            doc.contains("immutable body is extracted")
                && doc.contains("edited after publication"),
            "the release runbook must explain the curated immutable-note boundary")
    }

    // MARK: - Contract: releases originate from durable version tags

    @Test func releaseRequiresAnnotatedStableSemverTags() throws {
        let release = try Self.release()
        let doc = try Self.releasingDoc()

        #expect(
            release.contains("fetch-depth: 0"),
            "the release checkout must fetch the tag object, not only its peeled commit")
        #expect(
            release.contains("git cat-file -t"),
            "the release gate must distinguish annotated tags from lightweight tags")
        #expect(
            release.contains("TAG_OBJECT_TYPE") && release.contains("!= \"tag\""),
            "the release gate must reject lightweight tags")
        #expect(
            release.contains("not a stable v-prefixed SemVer tag"),
            "the release gate must reject malformed or prerelease tag names")
        #expect(
            doc.contains("git tag -a"),
            "the release runbook must create annotated tags")
        #expect(
            doc.localizedCaseInsensitiveContains("immutable releases"),
            "the release runbook must explain immutable release history")
    }

    // MARK: - Contract: the release build logs the exact toolchain before building

    /// The release jobs run on the same explicit image the CI matrix certifies, so the
    /// signed DMG cannot be built on a toolchain no lane has validated. `ci.yml` has
    /// forbidden the moving `macos-latest` image since the compatibility matrix landed;
    /// the lane that actually produces the artifact users install kept it until now.
    ///
    /// Toolchain logging stays required regardless: the image is pinned but still
    /// receives rolling updates, and `xcode-version: latest-stable` resolves at run
    /// time, so a DMG must remain traceable to the exact versions that built it.
    @Test func releaseGateLogsExactToolchainVersionsBeforeBuilding() throws {
        let action = try Self.toolchainAction()
        #expect(action.contains("sw_vers"), "release gate must log the macOS version (sw_vers)")
        #expect(action.contains("xcodebuild -version"), "release gate must log the Xcode version")
        #expect(action.contains("swift --version"), "release gate must log the Swift version")

        let release = try Self.release()

        // The DMG users install is built in `candidate`, which records its own toolchain. The
        // `verify` gate builds nothing, so it sets up no toolchain. The candidate restores no
        // package cache: the shipped build resolves its packages from a clean state.
        let candidate = try Self.job("candidate", in: release)
        try Self.expectToolchainSetUp(
            in: candidate, before: "run: ./scripts/build-dmg.sh", label: "release.yml candidate")
        // The opt-out is spelled out at the call site, so it does not hang on the action's default.
        #expect(
            candidate.contains(#"spm-cache: "false""#),
            "the signed release candidate must opt out of the package cache explicitly")
        #expect(
            !candidate.contains(#"spm-cache: "true""#),
            "the signed release candidate must not restore a package cache")
    }

    // MARK: - Contract: the release gate requires the tagged commit's green CI

    /// CI runs lint, the Debug and Release builds, the unit and UI suites, and
    /// the visual tour on every commit that lands on `main`, and uploads `.xcresult`
    /// bundles when any of it fails. The release `verify` gate reads those results for the
    /// tagged commit instead of re-running a subset of them. Assert it requires exactly
    /// the checks `ci.yml` defines, reads them with the permission that needs, waits for a
    /// bounded time only, builds nothing itself, and that `make lint` exercises the
    /// decision script's self-test.
    @Test func releaseGateRequiresTheTaggedCommitsCI() throws {
        let verify = try Self.job("verify", in: Self.release())

        let requiredPattern = try Regex(#"--required "([^"]+)""#)
        let gated = Set(
            verify.matches(of: requiredPattern).compactMap { $0.output[1].substring }
                .map(String.init))
        let defined = try Self.ciCheckNames()
        #expect(defined.count == 5, "ci.yml should define five checks, found \(defined)")
        #expect(
            gated == defined,
            "the release gate must require exactly ci.yml's checks: gated \(gated), defined \(defined)"
        )

        for fragment in [
            "checks: read",
            #"git rev-list -n 1 "${GITHUB_REF_NAME}""#,
            "/commits/${TAG_COMMIT}/check-runs",
            "--paginate",
            "45 * 60",
            "sleep 60",
        ] {
            #expect(verify.contains(fragment), "the release gate must contain `\(fragment)`")
        }
        for build in ["make lint", "make build", "make test", "setup-macos-toolchain"] {
            #expect(!verify.contains(build), "the release gate must not run `\(build)` itself")
        }

        let makefile = try Self.makefile()
        #expect(
            makefile.contains("verify-commit-ci.py --self-test")
                && makefile.contains(" commit-ci-check "),
            "make lint must execute the commit CI gate's self-test")
    }

    /// The check-run names `ci.yml` produces: each job's `name:`, expanded over its matrix
    /// `platform:` values when the name interpolates `matrix.platform`.
    private static func ciCheckNames() throws -> Set<String> {
        let ci = try Self.ci()
        var names: Set<String> = []
        // `docs-checks` replaces the macOS gates on documentation-only pull requests and is
        // skipped on every push, so the release gate cannot require it.
        for jobKey in ["checks", "build", "build-sequoia", "ui-test", "visual-tour"] {
            let job = try Self.job(jobKey, in: ci)
            let nameLine = try #require(
                job.split(separator: "\n").first { $0.hasPrefix("    name: ") },
                "`\(jobKey)` has no name")
            let name = String(nameLine.dropFirst("    name: ".count))
            guard name.contains("${{ matrix.platform }}") else {
                names.insert(name)
                continue
            }
            let platforms = job.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("platform: ") }
                .map { String($0.dropFirst("platform: ".count)) }
            #expect(!platforms.isEmpty, "`\(jobKey)` interpolates a platform but has no matrix")
            for platform in platforms {
                names.insert(
                    name.replacingOccurrences(of: "${{ matrix.platform }}", with: platform))
            }
        }
        return names
    }

    // MARK: - Contract: CI executes the full UI suite

    /// Compile-only `build-ui-tests` let UI-test failures accumulate silently on
    /// `main`; CI must actually execute the XCUITest suite. Assert `ci.yml` declares
    /// a dedicated job that probes the image's pre-authorized automation mode before
    /// running, executes `make test-ui` with `.xcresult` capture, bounds the job with
    /// a timeout (a blocked automation session hangs rather than fails), and uploads
    /// the bundle on failure.
    @Test func ciExecutesTheFullUITestSuite() throws {
        let ci = try Self.ci()

        let uiJobMarker = try #require(
            ci.range(of: "\n  ui-test:"),
            "ci.yml must declare the dedicated UI-test job")
        let uiJob = String(ci[uiJobMarker.lowerBound...])

        #expect(
            uiJob.contains("automationmodetool"),
            "the UI-test job must probe the image's automation authorization before the suite"
        )
        let invocation = try #require(
            uiJob.components(separatedBy: .newlines).first {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("make test-ui")
            },
            "the UI-test job must run `make test-ui`")
        #expect(
            invocation.contains("RESULT_BUNDLE="),
            "the UI-test run must capture an .xcresult bundle")
        #expect(
            uiJob.contains("timeout-minutes:"),
            "the UI-test job must bound its runtime — a blocked automation session hangs rather than fails"
        )
        #expect(
            uiJob.contains("if: failure()"),
            "the UI-test job must upload its .xcresult bundle on failure")

        // Skips must never be silent: if the job excludes tests (the
        // display-geometry-sensitive set), every run must annotate them.
        if uiJob.contains("TEST_UI_SKIP") {
            #expect(
                uiJob.contains("::warning"),
                "CI-skipped UI tests must be surfaced as warning annotations on every run")
        }
    }

    /// The `test-ui` Makefile target must honor `RESULT_BUNDLE` like the other
    /// xcodebuild targets, since that is how the CI UI-test job captures its bundle.
    @Test func makefileSupportsResultBundleCaptureForUITests() throws {
        let make = try Self.makefile()
        let target = try #require(
            make.range(of: "test-ui: project"),
            "Makefile must define the test-ui target")
        let body = String(make[target.lowerBound...])
        #expect(
            body.contains("$(RESULT_BUNDLE_FLAG)"),
            "the test-ui target must pass RESULT_BUNDLE_FLAG so CI can capture an .xcresult bundle"
        )
    }

    /// A second macOS XCUITest runner can steal focus and TestManager ownership,
    /// producing failures that look like product regressions. Both executable UI
    /// lanes must fail before deleting prior evidence or launching xcodebuild, and
    /// the parser must remain covered by the normal lint gate.
    @Test func makefilePreflightsUITestIsolation() throws {
        let make = try Self.makefile()
        let script = try Self.text("scripts", "check-ui-test-environment.py")

        let ordinaryStart = try #require(make.range(of: "\ntest-ui: project"))
        let ordinaryEnd = try #require(make.range(of: "\n## ui-test-preflight-check:"))
        let ordinary = String(make[ordinaryStart.lowerBound..<ordinaryEnd.lowerBound])
        let ordinaryPreflight = try #require(
            ordinary.range(of: "python3 scripts/check-ui-test-environment.py"))
        let ordinaryCleanup = try #require(ordinary.range(of: "rm -rf"))
        #expect(ordinaryPreflight.lowerBound < ordinaryCleanup.lowerBound)

        let visualStart = try #require(make.range(of: "\ntest-visual: project"))
        let visualEnd = try #require(make.range(of: "\n## perf:"))
        let visual = String(make[visualStart.lowerBound..<visualEnd.lowerBound])
        let visualPreflight = try #require(
            visual.range(of: "python3 scripts/check-ui-test-environment.py"))
        let visualCleanup = try #require(visual.range(of: "rm -rf"))
        #expect(visualPreflight.lowerBound < visualCleanup.lowerBound)

        #expect(make.contains("ui-test-preflight-check:"))
        #expect(make.contains("scripts/check-ui-test-environment.py --self-test"))
        #expect(script.contains("ps\", \"-ww\", \"-axo\", \"pid=,command="))
        #expect(script.contains("UITests-Runner.app/Contents/MacOS"))
        #expect(script.contains("does not terminate test processes automatically"))
    }

    // MARK: - Contract: the UI-test execution policy is documented

    @Test func releasingDocExplainsTheUITestPolicy() throws {
        let doc = try Self.releasingDoc()
        // The local compile-only command stays documented…
        #expect(
            doc.contains("make build-ui-tests"),
            "RELEASING.md must document the UI-test compile step")
        // …and the full suite executes in CI on the hosted runners.
        #expect(
            doc.contains("make test-ui"),
            "RELEASING.md must document the full UI suite command")
        #expect(
            doc.contains("automationmodetool"),
            "RELEASING.md must explain the pre-authorized automation mode that lets hosted runners execute the suite"
        )
        #expect(
            doc.localizedCaseInsensitiveContains("automation permission"),
            "RELEASING.md must explain the automation-permission requirement (interactive locally, pre-authorized in CI)"
        )
        #expect(
            doc.localizedCaseInsensitiveContains("active macOS UI-test runner"),
            "RELEASING.md must explain the foreign-runner isolation preflight")
    }

    // MARK: - Contract: CI is documented as a release gate

    @Test func releasingDocDocumentsTheCIGateAndDriftJob() throws {
        let doc = try Self.releasingDoc()
        #expect(
            doc.localizedCaseInsensitiveContains("drift"),
            "RELEASING.md must document the weekly drift watch")
        #expect(
            doc.localizedCaseInsensitiveContains(".xcresult"),
            "RELEASING.md must document the .xcresult-on-failure artifacts")
    }

    // MARK: - Contract: third-party actions are commit-SHA pinned

    /// Every `uses:` in every workflow and local composite action, all discovered on disk,
    /// must reference a full 40-character commit SHA, never a mutable `@vN`/`@branch` tag —
    /// workflows hold signing, license, deploy, and GitHub App keys, so a hijacked tag on a
    /// community action is a direct path to those secrets (the tj-actions incident pattern).
    /// A trailing `# vX.Y.Z` comment must record the human-readable version the SHA
    /// corresponds to, which is also what Dependabot rewrites when it bumps the pin.
    @Test func thirdPartyActionsArePinnedToCommitSHAs() throws {
        for (name, yaml) in try Self.workflows() + Self.compositeActions() {
            for violation in try Self.pinViolations(in: yaml) {
                Issue.record("\(name) \(violation)")
            }
        }
    }

    @Test(arguments: [
        "- uses: o/a@v1",
        "uses: o/a/.github/workflows/x.yml@main # v1",
        "- uses: o/a",
        "- { uses: o/a@v1 }",
        #"- { name: "step #1", uses: o/a@v1 }"#,
        #"- uses: "o/a@v1""#,
        "- uses: o/a@0123456789abcdef0123456789abcdef01234567",
        "- uses: o/a@0123456789abcdef0123456789abcdef01234567#branch # v1.2.3",
        "uses:",
        "steps: [uses: o/a@v1]",
        "- ? uses",
        "- uses: ./checked-out-repository/action",
        "- uses: ./.github/actions/../../checked-out-repository/action",
        "- uses: ./.github/actions/./x",
        "- uses: ./.github/actions/x/..",
        "- uses: ./.github/workflows/../../checked-out-repository/action",
        "- uses: ./.github/workflows/action",
        "- uses: docker://alpine:latest",
        "- uses: docker://alpine@sha256:0123456789abcdef",
    ])
    func pinRuleRejects(_ line: String) throws {
        #expect(try Self.pinViolations(in: line).count == 1)
    }

    @Test(arguments: [
        "statuses: write",
        "# uses: o/a@v1",
        "- uses: ./.github/actions/x",
        "uses: ./.github/workflows/x.yml",
        "- uses: o/a@0123456789abcdef0123456789abcdef01234567 # v1.2.3",
        "- uses: docker://alpine@sha256:"
            + "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    ])
    func pinRuleAccepts(_ line: String) throws {
        #expect(try Self.pinViolations(in: line).isEmpty)
    }

    @Test func pinRuleChecksEveryKeyOnALine() throws {
        let line = "steps: [{ uses: ./.github/actions/x }, { uses: o/a@v1 }]"
        #expect(try Self.pinViolations(in: line).count == 2)
    }

    /// Strict on purpose: a quoted or inline-mapping pin is reported too, because a missed
    /// mutable reference costs more than a rewritten line. Reads lines, so an escaped key
    /// such as `"\x75ses"` is out of reach.
    private static func pinViolations(in yaml: String) throws -> [String] {
        let usesKey = try Regex(
            #"(?:^|[\s{,\[])(?:["']?uses["']?\s*:|\?\s+["']?uses["']?\s*(?:#|$))"#)
        let comment = try Regex(#"\s#.*"#)
        let sha40 = try Regex(#"[0-9a-f]{40}"#)
        // Any other local path, or one with a `.` or `..` component, could reach a checked-out action.
        let scannedPath = try Regex(
            #"\./\.github/(?:actions(?:/[\w-][\w.-]*)+|workflows/[\w-][\w.-]*\.ya?ml)"#)
        let imageDigest = try Regex(#"docker://[^\s@]+@sha256:[0-9a-f]{64}"#)
        var violations: [String] = []
        for (index, line) in yaml.components(separatedBy: .newlines).enumerated()
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
            for key in line.matches(of: usesKey) {
                let value = line[key.range.upperBound...].replacing(comment, with: "")
                    .trimmingCharacters(in: .whitespaces)
                if value.wholeMatch(of: scannedPath) != nil
                    || value.wholeMatch(of: imageDigest) != nil
                {
                    continue
                }
                let ref = value.lastIndex(of: "@").map { value[value.index(after: $0)...] } ?? ""
                if ref.wholeMatch(of: sha40) == nil {
                    violations.append(
                        "line \(index + 1): `uses: \(value)` must pin a 40-char commit SHA, an image"
                            + " digest, or a local path under `.github`")
                } else if !line.contains("# v") {
                    // Auditors and Dependabot's bump both rely on the version comment.
                    violations.append(
                        "line \(index + 1): `uses: \(value)` must carry a `# vX.Y.Z` version comment"
                    )
                }
            }
        }
        return violations
    }

    // MARK: - Contract: the documented coverage set matches the enforced one

    /// The release guide states which binaries the coverage floor is weighted across, and
    /// contributors read it as the contract. When the domain and rendering modules were
    /// extracted the guard started summing five targets while the guide still named three,
    /// so the documented contract was simply wrong — and nothing noticed, because prose
    /// and code drift apart silently.
    ///
    /// Derives the expected set from the guard itself rather than hardcoding it here, so
    /// the next change to the target set fails on the documentation instead of shipping a
    /// second wrong contract.
    @Test func theReleaseGuideNamesEveryTargetTheCoverageGuardSums() throws {
        let guardSource = try Self.coverageGuard()
        let setStart = try #require(guardSource.range(of: "PRODUCTION_TARGETS = {"))
        let setEnd = try #require(
            guardSource.range(of: "}", range: setStart.upperBound..<guardSource.endIndex))
        let body = guardSource[setStart.upperBound..<setEnd.lowerBound]
        let targets =
            body
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("\"") && $0.hasSuffix("\"") }
            .map { $0.dropFirst().dropLast() }
        #expect(targets.count >= 3, "the guard must declare its production targets inline")

        let doc = try Self.releasingDoc()
        for target in targets {
            #expect(
                doc.contains("`\(target)`"),
                "RELEASING.md must name \(target) among the binaries the coverage floor covers")
        }
    }

    // MARK: - Contract: performance measurements survive the run that produced them

    /// The performance step annotates a fixture only when it crosses its soft target, so
    /// drift underneath one is invisible: a fixture moving from 180 ms to 290 ms against a
    /// 300 ms target produces no signal at all. Retaining the measurements per row is what
    /// makes a later comparison against a recorded baseline possible, so assert the
    /// collection and upload stay wired and stay unique per compatibility row.
    @Test func ciRetainsPerformanceMeasurementsPerRow() throws {
        let ci = try Self.ci()
        #expect(
            ci.contains("PERF-JSON"),
            "CI must collect the machine-readable measurements the suite emits")
        #expect(ci.contains("perf-measurements.jsonl"))
        #expect(
            ci.contains("name: perf-measurements-tahoe-26"),
            "measurement artifacts must be unique per compatibility row")

        let perf = try Self.text("Tests", "PerformanceTests.swift")
        #expect(
            perf.contains(#"PERF-JSON {"label""#),
            "the suite must emit each measurement in a machine-readable form")
    }

    /// The retained medians are compared with the medians recorded for each platform, which
    /// is what makes drift under a soft target visible. The comparison only warns: shared
    /// runners vary by about 40% between runs, so `scripts/check-perf.py` scales the baseline
    /// by the run's overall speed, and its self-test (under `make lint`) pins that it returns
    /// success whatever it finds. A baseline for every matrix platform must exist and say
    /// which runs it came from; each scenario it records must still be one the suite emits.
    /// A new scenario is not required to have one yet, since only a run on `main` can
    /// measure it.
    @Test func ciComparesPerformanceMediansWithRecordedBaselines() throws {
        let build = try Self.job("build", in: Self.ci())
        let collect = try #require(build.range(of: "name: Collect performance measurements"))
        let compare = try #require(build.range(of: "name: Compare performance with the baseline"))
        #expect(collect.lowerBound < compare.lowerBound, "the comparison reads the collected file")
        let nextStep = build[compare.upperBound...].range(of: "\n      - ")?.lowerBound
        let step = String(build[compare.lowerBound..<(nextStep ?? build.endIndex)])
        #expect(step.contains("if: always()"), "a failed perf step must still be compared")
        #expect(
            step.contains(
                #"run: python3 scripts/check-perf.py --measurements perf-measurements.jsonl --baseline "scripts/perf-baselines/tahoe.json""#
            ))

        let make = try Self.makefile()
        let lintScripts = try Self.lintScriptTargets(in: make)
        #expect(
            lintScripts.contains("perf-check"), "make lint-scripts must run the self-test")
        #expect(make.contains("perf-check:\n\tpython3 scripts/check-perf.py --self-test"))

        let platforms = step.matches(of: #/scripts/perf-baselines/(\w+)\.json/#).map {
            String($0.output.1)
        }
        #expect(platforms == ["tahoe"])
        #expect(build.contains(#"COVERAGE_PLATFORM="\#(platforms.first ?? "")""#))
        let suite = try Self.text("Tests", "PerformanceTests.swift")
        for platform in platforms {
            let data = try Data(
                contentsOf: Self.url("scripts", "perf-baselines", "\(platform).json"))
            let baseline = try #require(
                try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(baseline["schemaVersion"] as? Int == 1)
            #expect(
                (baseline["sources"] as? [String])?.isEmpty == false,
                "\(platform) baseline must record the runs it was measured on")
            let medians = try #require(baseline["medians"] as? [String: NSNumber])
            #expect(!medians.isEmpty)
            for label in medians.keys.sorted() {
                #expect(
                    suite.contains("label: \"\(label)\""),
                    "\(platform) baseline records \(label), which PerformanceTests no longer emits")
            }
        }
    }

    /// No workflow may pass `secrets: inherit` to a reusable workflow, and staged `.p8`
    /// private keys must always be removed before subsequent steps or job exit.
    @Test func workflowsAvoidSecretsInheritAndCleanStagedPrivateKeys() throws {
        let workflowsURL = Self.url(".github", "workflows")
        let files = try FileManager.default.contentsOfDirectory(
            at: workflowsURL, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "yml" || $0.pathExtension == "yaml" }

        for file in files {
            let content = try String(contentsOf: file, encoding: .utf8)
            #expect(
                !content.contains("secrets: inherit"),
                "\(file.lastPathComponent) must pass explicit secrets instead of secrets: inherit")
        }

        let centinelaExecute = try Self.text(".github", "workflows", "centinela-execute.yml")
        #expect(
            centinelaExecute.contains("centinela: draft-pr")
                && centinelaExecute.contains("/centinela draft-pr")
                && centinelaExecute.contains("/centinela fix-nits"),
            "centinela-execute.yml must filter triggers before calling the reusable workflow")

        let release = try Self.release()
        #expect(
            release.contains("rm -f \"${RUNNER_TEMP}/notary-key.p8\""),
            "release.yml must remove the staged notarization key before third-party actions run")

        let appstore = try Self.appstore()
        #expect(
            appstore.contains("rm -f \"${RUNNER_TEMP}/appstore-key.p8\""),
            "appstore.yml must remove the staged App Store Connect API key in an always() step")
    }

    private static func lintScriptTargets(in makefile: String) throws -> Set<String> {
        let scriptsLine = try #require(
            makefile.split(separator: "\n").first { $0.hasPrefix("LINT_SCRIPTS :=") })
        let lintScriptsRule = try #require(
            makefile.split(separator: "\n").first { $0.hasPrefix("lint-scripts:") })
        let lintRule = try #require(
            makefile.split(separator: "\n").first { $0.hasPrefix("lint:") })
        #expect(lintScriptsRule.contains("$(LINT_SCRIPTS)"))
        #expect(lintRule.contains("lint-scripts") && lintRule.contains("lint-swift"))
        return Set(
            scriptsLine.dropFirst("LINT_SCRIPTS :=".count)
                .split(separator: " ")
                .map(String.init))
    }

}
