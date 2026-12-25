import Foundation
import Testing

@Suite("Platform support contract")
struct PlatformSupportContractTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func everyGeneratedTargetAndHomebrewUseTheSequoiaFloor() throws {
        let project = try Self.text("project.yml")
        #expect(project.contains("macOS: \"15.0\""))
        // Every per-target declaration must sit on the floor; the project-wide default is
        // the nested `macOS: "15.0"` checked above.
        let declaredFloors =
            project
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("deploymentTarget: \"") }
        #expect(!declaredFloors.isEmpty, "project.yml declares no deployment target at all")
        let offenders = Set(declaredFloors.filter { $0 != "deploymentTarget: \"15.0\"" })
        #expect(
            offenders.isEmpty,
            """
            Every generated target must declare the Sequoia floor. Found: \
            \(offenders.sorted().joined(separator: ", "))
            """)

        // Sparkle hosts below the floor must never be offered an update they cannot run,
        // so the appcast check follows whatever floor project.yml declares.
        let floor = try #require(
            project.firstMatch(of: #/macOS: "(\d+\.\d+)"/#)?.output.1)
        #expect(
            try Self.text(".github/workflows/release.yml").contains(
                "check-appcast-requirements.py --minimum-system-version \(floor) "))

        let cask = try Self.text("packaging/Casks/vitrine.rb")
        #expect(cask.contains("depends_on macos: :sequoia"))
        #expect(!cask.contains("depends_on macos: :sonoma"))
        #expect(!cask.contains("depends_on macos: :tahoe"))
    }

    /// Sparkle offers a release to all Macs at once when the feed has no interval, and a phased
    /// release alone in the feed leaves the later groups without an update. An urgent version
    /// that does not match the release would stay phased without any error.
    @Test func releaseFeedIsPhasedUnlessThisVersionIsUrgent() throws {
        let workflow = try Self.text(".github/workflows/release.yml")
        let start = try #require(
            workflow.range(of: "- name: Generate signed Sparkle appcast")?.upperBound)
        let end = try #require(workflow[start...].range(of: "\n      - name: ")?.lowerBound)
        let step = workflow[start..<end]

        #expect(step.contains("PHASED_ROLLOUT_INTERVAL: \"86400\""))
        let flag = "--phased-rollout-interval \"${ROLLOUT_INTERVAL}\""
        let marker = try #require(
            step.range(of: "scripts/mark-informational-update.py")?.lowerBound)
        #expect(step[..<marker].contains(flag), "generate_appcast must write the interval")
        #expect(step[marker...].contains(flag), "the appcast check must verify the interval")

        #expect(
            step[..<marker].contains("--maximum-versions 0"),
            "generate_appcast must not drop an update that later groups still need")
        #expect(
            step[marker...].contains("--previous-version \"${PREVIOUS_VERSION#v}\""),
            "a stale live feed must fail the check")

        let choice = try #require(
            step.range(of: "if [ \"${IMMEDIATE_ROLLOUT_VERSION}\" = \"${VERSION}\" ]; then"))
        let branches = step[choice.upperBound...].components(separatedBy: "\n          fi\n")[0]
            .components(separatedBy: "\n          else\n")
        try #require(branches.count == 2)
        #expect(branches[0].contains("ROLLOUT_INTERVAL=0"), "an urgent fix must skip the phases")
        #expect(!branches[0].contains("curl"), "a broken live feed must not block an urgent fix")
        #expect(branches[1].contains("-o dist/appcast.xml"), "phases build on the live feed")
        let urgent = try #require(
            step.firstMatch(of: #/IMMEDIATE_ROLLOUT_VERSION: "([^"]*)"/#)?.output.1)
        let version = try ProjectVersion.marketing()
        #expect(
            urgent.isEmpty || urgent == version,
            "IMMEDIATE_ROLLOUT_VERSION must be empty or \(version), found \(urgent)")
    }

    @Test func everyBuildTargetsAppleSiliconOnly() throws {
        let project = try Self.text("project.yml")
        #expect(project.contains("ARCHS: arm64"))
        #expect(try Self.text("packaging/Casks/vitrine.rb").contains("depends_on arch: :arm64"))
        for path in ["Makefile", "scripts/build-dmg.sh", "scripts/qa-release.sh"] {
            #expect(
                !(try Self.text(path)).contains("x86_64"),
                "\(path) must not build or require x86_64")
        }
    }

    @Test func engineeringDocumentsAgreeOnTheSequoiaFloor() throws {
        let expected: [(String, String)] = [
            ("CONTRIBUTING.md", "macOS 15+ on Apple silicon"),
            ("docs/PROJECT.md", "deployment floor is macOS 15 Sequoia"),
            ("docs/ARCHITECTURE.md", "public binary floor is macOS 15 Sequoia"),
            ("docs/APP-STORE.md", "15.0 (Sequoia)"),
            ("docs/RELEASING.md", "macOS 15.0 Sequoia"),
        ]

        for (path, phrase) in expected {
            #expect(try Self.text(path).contains(phrase), "\(path) must contain \(phrase)")
        }
    }

    /// Public copy across README, website, and onboarding/agent docs agrees on the
    /// shipped macOS 15 Sequoia floor.
    @Test func publicCopyMatchesTheSequoiaFloor() throws {
        let readme = try Self.text("README.md")
        #expect(readme.contains("platform-macOS%2015%2B"))
        #expect(!readme.contains("platform-macOS%2026%2B"))

        let expected: [(String, String)] = [
            ("README.md", "macOS **15.0+** (Sequoia or later) on Apple silicon"),
            ("site/src/i18n/content.ts", "macOS 15+"),
            ("site/src/i18n/comparisons.ts", "macOS 15+"),
            ("site/src/layouts/BaseLayout.astro", "operatingSystem: 'macOS 15 Sequoia or later'"),
            ("docs/FIRST-CAPTURE.md", "runs on macOS 15 or later"),
            ("docs/AGENT-COOKBOOK.md", "macOS 15 or later"),
            ("docs/skills/vgrab/SKILL.md", "macOS 15+"),
        ]
        for (path, phrase) in expected {
            #expect(try Self.text(path).contains(phrase), "\(path) must contain \(phrase)")
        }

        let releasing = try Self.text("docs/RELEASING.md")
        #expect(
            releasing.contains("The public floor copy"),
            "RELEASING.md must tell release prep to move the public floor copy")
    }

    private static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}

/// Keeps the version consolidation from eroding.
///
/// Before this contract, seven places parsed `MARKETING_VERSION` out of `project.yml`
/// in two dialects: a permissive one that accepted `1.3.0-beta.1`, and a strict one
/// that matched nothing on that same input. The release workflow read the permissive
/// dialect while the site build read the strict one, so a prerelease version would have
/// let one proceed and hard-failed the other.
@Suite("Version parser consolidation")
struct VersionParserConsolidationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Files allowed to spell out a version pattern, each for a stated reason.
    ///
    /// `project.ts` is the one *reader*: Astro reads `project.yml` at build time inside
    /// Vite, where shelling out to the script is not available, so it carries the same
    /// dialect instead — which the test below pins. `bump-version.sh` is a *writer*: its
    /// anchored substitutions are the inverse operation, and they must name the keys to
    /// rewrite them.
    private static let sanctioned: Set<String> = [
        "site/src/lib/project.ts",
        "scripts/bump-version.sh",
    ]

    /// Source roots this repository owns, listed rather than excluded: an allowlist
    /// cannot be defeated by a new scratch directory appearing beside them, which an
    /// exclude list can (agent worktrees under `.claude/` did exactly that).
    private static let sourceRoots = [
        "Vitrine", "VitrineDomain", "VitrineRendering", "VitrineCLI", "VitrineMenuBarHelper",
        "Tests", "DomainTests", "RenderingTests", "RepositoryTests", "UITests",
        "scripts", "site/src", ".github", "docs", "packaging",
    ]

    /// Flags a version key followed closely by a regex capture group.
    ///
    /// Deliberately matches the *shape* of an extraction rather than a fixed dialect.
    /// The first version of this test looked for the literal `([`, which is the shape of
    /// the parsers this change deleted — and would therefore have missed a copy of the
    /// dialect it standardised on, `((?:0|[1-9]…`. Swift string interpolation, `\(`, is
    /// not a capture group and is excluded.
    ///
    /// Limits worth knowing: this catches a spelled-out extraction, which is how every
    /// parser here was written and how a copy-paste would arrive. It does not catch one
    /// assembled from pieces at runtime. `releaseAndSiteReadTheVersionThroughOneScript`
    /// covers the other direction, that the real call sites still go through the script.
    private static func extractionOffenders(in line: Substring) -> Bool {
        let keys = ["MARKETING_VERSION" + ":", "CURRENT_PROJECT_VERSION" + ":"]
        let text = String(line)
        for key in keys {
            guard let keyRange = text.range(of: key) else { continue }
            let window = text[keyRange.upperBound...].prefix(40)
            var previous: Character = " "
            for character in window {
                if character == "(" && previous != "\\" { return true }
                previous = character
            }
        }
        return false
    }

    @Test func noFileSpellsOutItsOwnVersionExtraction() throws {
        var offenders: [String] = []
        for relativePath in try Self.sourceFiles()
        where !Self.sanctioned.contains(relativePath) {
            let contents = try String(
                contentsOf: Self.root.appending(path: relativePath), encoding: .utf8)
            for line in contents.split(separator: "\n", omittingEmptySubsequences: false)
            where Self.extractionOffenders(in: line) {
                offenders.append("\(relativePath): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(
            offenders.isEmpty,
            """
            Read the version through scripts/project-version.sh (shell, CI) or \
            ProjectVersion (Swift tests) instead of a new regex: \
            \(offenders.sorted().joined(separator: " | "))
            """)
    }

    @Test func theSiteCarriesTheSameDialectAsTheScript() throws {
        let site = try String(
            contentsOf: Self.root.appending(path: "site/src/lib/project.ts"), encoding: .utf8)
        let script = try String(
            contentsOf: Self.root.appending(path: "scripts/project-version.sh"), encoding: .utf8)

        // Both must reject prereleases and leading zeros, which is the dialect the
        // release tag guard enforces.
        #expect(site.contains("(?:0|[1-9]\\d*)\\.(?:0|[1-9]\\d*)\\.(?:0|[1-9]\\d*)"))
        #expect(script.contains("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$"))
    }

    private static func sourceFiles() throws -> [String] {
        let extensions: Set<String> = ["sh", "py", "yml", "yaml", "swift", "ts", "rb", "md"]
        var files: [String] = ["Makefile"]
        for sourceRoot in sourceRoots {
            guard
                let walker = FileManager.default.enumerator(
                    at: root.appending(path: sourceRoot), includingPropertiesForKeys: nil)
            else { continue }
            for case let url as URL in walker where extensions.contains(url.pathExtension) {
                files.append(try #require(url.subpath(under: root)))
            }
        }
        return files
    }
}
