# Releasing Vitrine

> **First time shipping?** One-time account and credential setup (the Apple Developer
> account, signing certificate, notary/Sparkle keys, and the GitHub Pages/Homebrew-tap
> infra) is out of scope here; this file assumes those credentials exist and covers
> running the pipeline.

Vitrine's canonical distribution channels are a Developer ID-signed, notarized DMG
attached to a GitHub release and the Homebrew cask that consumes it. The Mac App Store
is an optional secondary GUI-only channel and never blocks a direct-channel release. The
pipeline degrades gracefully: without signing
secrets it still produces an **unsigned** DMG for local development — but that
unsigned build is **never production-ready** (Gatekeeper rejects it). Tag-triggered
release candidates do **not** degrade: missing signing, notarization, Sparkle, or PRO
credentials fail before packaging. See
[Signing, notarization & Gatekeeper](#signing-notarization--gatekeeper).

## Routine release, step by step

A release is a preparation pull request followed by an annotated tag on its squash commit.
Pushing the tag triggers `.github/workflows/release.yml`, which verifies CI, signs and
notarizes the DMG on a GitHub-hosted runner, runs automated artifact QA on a fresh runner,
publishes the immutable GitHub release, re-verifies the public DMG, updates Homebrew and the
Sparkle appcast, and refreshes the marketing site. Nothing is signed or notarized on a
laptop. Manual clean-Mac QA is optional and run on demand before or after a release rather
than gating publication. An agent can follow this section top to bottom; the sections below
hold the detail behind each step.

1. **Agree the version and build.** The last release is
   `git tag --list 'v*' --sort=-v:refname | head -1`; the current values are
   `scripts/project-version.sh` and `CURRENT_PROJECT_VERSION` in `project.yml`. Use stable
   SemVer: patch when `[Unreleased]` only fixes, minor when it adds, major for a breaking
   change (2.0.0 raised the floor to macOS 26). The build is the current build plus one
   (2.1.0 shipped as build 41 after 2.0.0's 40). The author confirms both before anything
   changes.
2. **Open the preparation pull request** from a worktree on `origin/main`, on a
   `release/vX.Y.Z` branch, titled `chore(release): prepare Vitrine vX.Y.Z (build N)`.
   Past titles: `chore(release): prepare Vitrine v2.1.0 (build 41)`,
   `chore(release): prepare 2.0.0`, `chore(release): prepare v1.3.0`. It contains:
   - `make bump VERSION=X.Y.Z BUILD=N`, which rewrites `project.yml`, `CLIVersion.swift`,
     the cask template, `Commercial.astro`, `docs/APP-STORE.md` and the README version
     sites, then prints the prose left to write.
   - `CHANGELOG.md`: `[Unreleased]` becomes `## [X.Y.Z] - YYYY-MM-DD` under a fresh empty
     `## [Unreleased]`, with the `[Unreleased]` and new `[X.Y.Z]` compare links. That
     section becomes the GitHub release body verbatim and must hold at least one `### `
     heading.
   - The What's New entry in `Vitrine/Help/ReleaseNotes.swift` and its Spanish strings in
     `Vitrine/Resources/Localizable.xcstrings` (see *Release notes* below).
   - The website highlights: `cl.headline` and `cl.h1`–`cl.h4` in both language blocks of
     `site/src/i18n/content.ts`, plus the first highlight that
     `site/scripts/validate-build.mjs` pins in English and Spanish. Production hides them
     until the release is public.
   - The public floor copy, only when the deployment floor changed since the last release:
     `README.md` (badge and *Requirements*), the floor phrases in `site/src/i18n/content.ts`,
     `site/src/layouts/BaseLayout.astro`, `docs/FIRST-CAPTURE.md`, `docs/AGENT-COOKBOOK.md`
     and `docs/skills/vgrab/SKILL.md`, the floor checks in `site/scripts/validate-build.mjs`,
     and the expectations in `PlatformSupportContractTests`. They stay on the shipped floor
     until this pull request because every push to `main` deploys the site.
   - For an urgent fix that every Mac needs at once, `IMMEDIATE_ROLLOUT_VERSION: "X.Y.Z"` in
     `.github/workflows/release.yml`. Every fix for a bad release needs it (*Stopping a bad
     rollout*). It cannot change after the tag. The next preparation pull request empties it
     again, and `PlatformSupportContractTests` fails until it does.
   - Docs that compare current source with the previous download (the `git grep` under
     *Post-release follow-up*), and `docs/HELP.md` when Help changed.

   Before pushing, run `make lint`, `make changelog-check`, `make test` and
   `cd site && npm test`; when a visual change landed, also `make gallery` and review the
   diff. Squash-merge it once CI is green and the author approves. **Its squash commit on
   `main` is the release commit.**
3. **Prove the release commit.** A normal push to `main` runs only `Static checks (Linux)`
   and skips the macOS lanes, so trigger the full CI suite on `main` right after merging
   the release preparation pull request:

   ```bash
   gh workflow run ci.yml --ref main
   ```

   (`ci.yml` has no dispatch inputs.) Dispatch it while `main` still points at the release
   commit: the run's checks attach to the commit it executes. The tag run requires all five
   checks to have succeeded on `${RELEASE_COMMIT}`:

   ```bash
   gh api "repos/johnny4young/vitrine/commits/${RELEASE_COMMIT}/check-runs?per_page=100" \
     --jq '.check_runs[] | "\(.name)  \(.conclusion)"'
   # Static checks (Linux), Build & test · Tahoe 26, Build & test · Sequoia 15,
   # UI tests · Tahoe 26, Visual tour · Tahoe 26
   ```
4. **Check the prerequisites.** `gh secret list --repo johnny4young/vitrine` must list the
   names in *Credentials (repository secrets)*: `MACOS_CERTIFICATE_P12`,
   `MACOS_CERTIFICATE_PASSWORD`, `MACOS_CODE_SIGN_IDENTITY`, `MACOS_NOTARY_TEAM_ID`, the
   App Store Connect key trio `MACOS_NOTARY_KEY_ID` / `MACOS_NOTARY_KEY_ISSUER_ID` /
   `MACOS_NOTARY_KEY_P8` (the configured notarization style), `SPARKLE_EDDSA_PRIVATE_KEY`
   and `VITRINE_LICENSE_SIGNING_KEY` for packaging, plus `TAP_DEPLOY_KEY`,
   `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` for publication and distribution. Never read or print
   their values. `gh variable list --repo johnny4young/vitrine` must list the public Polar
   settings `VITRINE_POLAR_ORGANIZATION_ID`, `VITRINE_POLAR_BENEFIT_ID`,
   `VITRINE_POLAR_CHECKOUT_URL` and `PUBLIC_POLAR_CHECKOUT_PRO` (the website's checkout
   link, an `https://buy.polar.sh/` URL). `gh auth status` must have write access to this repository. Where the original
   Developer ID `.p12` and App Store Connect key are kept, and when the certificate
   expires: ask the author.
5. **Tag the release commit** once the author explicitly approves. Pushing a `vX.Y.Z` tag
   publishes an immutable release once the automated gates pass. Tag the squash commit
   explicitly, because `main` may have moved, and never from the author's own checkout.
   Push that one tag by name, never with `git push --tags`. First let the previous release's
   run end, or cancel it if this release replaces it: a run that ends later puts its own
   feed and cask back:

   ```bash
   git fetch origin --tags
   git tag -a "vX.Y.Z" "${RELEASE_COMMIT}" -m "Vitrine vX.Y.Z"
   git push origin "vX.Y.Z"
   ```

6. **Watch the release run.** `gh run list --workflow release.yml --event push --limit 1`
   gives its run ID; `gh run watch <run-id>` follows it. `verify`, `candidate`,
   `candidate-qa`, `publish`, `published-qa`, `distribute`, and `deploy-site` must all
   succeed. The release title is the bare tag (`v2.3.0`, `v2.1.0`, `v2.0.0`), and its body
   is the CHANGELOG section starting at its first `### ` heading. Neither is typed by hand.
7. **Verify it is live.** Once the tag run is green:

   ```bash
   gh release view vX.Y.Z --json name,isImmutable,assets --jq '.name, .isImmutable, .assets[].name'
   curl -fsSL https://johnny4young.github.io/vitrine/appcast.xml \
     | grep -E 'shortVersionString|phasedRolloutInterval'
   gh api repos/johnny4young/homebrew-tap/contents/Casks/vitrine.rb --jq .content \
     | base64 -d | grep -E '^ +(version|sha256) '
   curl -fsSL https://vitrineframe.app/ | grep -o 'data-release-version="[^"]*"'
   ```

   Each must name `X.Y.Z`, and the cask's `sha256` must match the release's
   `Vitrine-X.Y.Z.dmg.sha256`. In the feed, `X.Y.Z` comes first and its
   `phasedRolloutInterval` must be `86400`, or `0` for an urgent fix. Older versions may
   follow it (*Appcast published with each release*). Optional post-release checks
   (build-provenance attestation
   with `gh attestation verify`, clean-Mac manual QA in *Release artifact QA*, and the N to
   N+1 Sparkle install in *Testing an update from N to N+1*) can be run whenever the author
   wants them.
8. **Symbols.** The release pipeline does not keep the Release build's dSYM: the
   `candidate` runner discards `build/`, and only the App Store workflow uploads symbols.
   Whether to retain it for the direct-download channel: ask the author.
9. **Clean up.** Remove the preparation worktree (the merged branch is deleted on GitHub
   automatically) and any local `dist/` or downloaded QA folders. Open a follow-up pull
   request for any doc the post-release `git grep` still finds.

## One command, locally

```bash
VERSION=0.1.0 ./scripts/build-dmg.sh
# → dist/Vitrine-0.1.0.dmg  (+ prints the SHA-256)
```

`VERSION` only names the DMG file; the app's version and build always come from
`project.yml`.

## Tagged release (CI)

Pushing a tag triggers `.github/workflows/release.yml`:

```bash
VERSION=0.1.0
RELEASE_COMMIT=<squash commit of the preparation pull request>
git fetch origin --tags
git tag -a "v${VERSION}" "${RELEASE_COMMIT}" -m "Vitrine v${VERSION}"
git push origin "v${VERSION}"
```

When the `Release tags` ruleset is active (`gh api repos/johnny4young/vitrine/rulesets`),
only the repository admin role can create, move or delete `v*` tags, so an app, a workflow
token or another collaborator cannot start a release. It does not stop a mistaken push with
the admin's own credentials.

Release tags must be annotated and use stable SemVer with a `v` prefix. The tag run
rejects lightweight, prerelease, or malformed tags, requires CI to have passed on the
tagged commit, requires every production signing/notarization/update/activation secret,
and builds the signed, notarized DMG. It then generates the checksum, SBOM, signed
appcast, Homebrew metadata, and curated changelog notes, attests the DMG, and uploads them
as a `release-candidate-vX.Y.Z` Actions artifact retained for 30 days.

The tag run does not rebuild or retest the commit. CI already ran lint, both builds, the
unit and UI suites, and the visual tour on it when it landed on `main`, so the `verify` job
reads that commit's check runs instead: `Static checks (Linux)` and the Tahoe build, UI
test and visual tour jobs must all have succeeded. A tag pushed right after its commit
merges usually finds that CI still running; `verify` waits up to 45 minutes for it and
fails if a check fails, is cancelled or skipped, or never appears. Only the newest run of
each check counts, so a flaky job that passes when re-run in CI unblocks the tag: re-run
the failed `verify` job afterwards, as you would after CI outlasts the wait. A real failure
means fixing `main` and moving the tag to a commit whose CI passed.

Most pushes to `main` run only the build, often reusing their pull request's (see
*Continuous integration*), but a commit that changes `project.yml` runs every gate,
including the UI suite and the visual tour, so tag the version-bump commit. If `verify` reports skipped checks on another commit, run
CI on the tag with `gh workflow run ci.yml --ref "v${VERSION}"`, then re-run `verify`
once that run passes.

A fresh runner (`candidate-qa`) downloads the uploaded candidate, verifies its manifest and
SHA-256, and runs `scripts/qa-release.sh`. Only after `candidate-qa` succeeds does `publish`
verify the distribution secrets and digest and create the immutable GitHub release. A third
runner (`published-qa`) then downloads the public DMG and proves it still matches the built
candidate and passes `scripts/qa-release.sh` before `distribute` updates Homebrew and the
production Sparkle feed and `deploy-site` refreshes the marketing site.

## Post-release follow-up

GitHub immutable releases are enabled: after publication, the tag, release notes, and
attached artifacts cannot be altered or replaced. If a published artifact is wrong,
fix the source and publish a new patch version instead of rewriting release history.

After a release is published, update the notes that describe current source against
the previous download: run
`git grep -n -i -E '<previous>|current source|current-source|código actual'` and review `docs/` (for example
the agent cookbook, capabilities, and documentation export), the README Status section,
and the EN/ES website copy in `site/src/i18n/` and `site/src/components/CLIDocsPage.astro`.

## Continuous integration

CI is a release gate, not just a compile check.

- **`.github/workflows/ci.yml`** runs on every push to `main`, every pull request, and
  manual `workflow_dispatch`. Its macOS gates run on `macos-26` (Tahoe), plus a focused
  `macos-15` fallback check (`VitrineHostedProbe`), while targeting the `15.0` Sequoia
  deployment floor under literal job names: a skipped matrix job reports its unexpanded
  name, which never satisfies a required check. Before building, each job records the exact
  image, Xcode, and Swift versions into the job summary, so a green or red result is always
  tied to a known environment.
  - **`Static checks (Linux)`** runs shellcheck, ruff, `make -j4 lint-scripts`, workflow YAML
    validation, `CHANGELOG` version lockstep, String Catalog coverage, `ARCHITECTURE.md`
    drift checks, golden manifest integrity, and (when `site/`, `deploy-site.yml`, or
    `release.yml` changed, or on push/dispatch) static website validation.
  - **Pull requests use tiered macOS gating.** `scripts/classify-ci-changes.sh` reads the
    pull request's changed files (Bash 3.2+ and Git only; `make ci-changes-check` tests its
    fixtures). Non-app PRs (docs, `site/`, `.design-sync/`, `.claude/`, `.agents/`, root
    Markdown, `LICENSE`) skip macOS completely. Repository-contract, script-only,
    `dependabot.yml`, `ruff.toml`, and workflow PRs run `make test-repository` via the
    hostless `VitrineRepository` scheme; `ci.yml`, `release.yml`, and `appstore.yml` run the
    full suite instead. `UITests`-only PRs run `make build-ui-tests`. Regular Swift PRs run
    `make lint-swift` and a single clean `make test-ci-coverage` build whose log feeds
    `scripts/check-swift-features.mjs`. `Build & test · Sequoia 15` runs on PRs only when
    macOS 15 availability/fallback surfaces, `project.yml`, `Makefile`, or `ci.yml` change.
    The classifier lists both sides of a rename and fails closed on any error.
    A changed `scripts/*-version.env` pin or `scripts/fetch-*.sh` script runs the full suite.
  - **Certification dispatch (`workflow_dispatch`) runs every gate.** Manual dispatch runs
    `make lint-swift`, `make qa-handoff-check`, `make build-release` (feeding
    `scripts/check-swift-features.mjs`), `make test-ci-coverage`, `make perf`, strict
    `make test-goldens` on the pinned baseline Xcode, `Build & test · Sequoia 15`, full
    **`UI tests`** (`make test-ui`), and strict **`Visual tour`** (`make test-visual`).
    The Swift Package Manager download cache is restored between runs (keyed on
    `project.yml`) to cut build time without risking a stale build.
- **Pushes to `main` skip macOS.** A push runs `Static checks (Linux)` only; before tagging
  a release, run manual `workflow_dispatch` on `main` (`gh workflow run ci.yml --ref main`)
  so all five checks required by `release.yml` succeed on the tagged commit.
- **`.xcresult` on failure.** The build and test steps pass `RESULT_BUNDLE=…` to
  `make`, and on any failure CI uploads the resulting `.xcresult` bundles (plus the
  golden-diff and launch-gallery artifacts) so a failure can be triaged offline
  without re-running CI.
- **On-demand full run.** A manual *Run workflow* (`workflow_dispatch`, no daily cron
  schedule) runs every gate, including the whole UI suite and the visual tour, and
  catches toolchain/image drift when GitHub rolls the explicit image and its bundled
  Xcode/SDKs. Locally, run `make check-pr`, `make test-ui`, and `make test-visual`.
- **Pinned release tooling and dependency inventory.** CI downloads XcodeGen's official
  universal release archive, verifies its pinned SHA-256 digest, and installs it into a
  runner-local prefix instead of depending on Homebrew's moving formula. A weekly workflow
  compares both the XcodeGen and Sparkle versions and checksums with GitHub's published
  release metadata. Each GitHub release includes a versioned SPDX JSON SBOM alongside the
  DMG and checksum.
- **Focused sanitizer early warning.** `sanitizers.yml` runs Address Sanitizer over
  bounded input/parser/allocation logic and Thread Sanitizer over cancellation and
  waiter lifecycles on manual `workflow_dispatch` (no weekly cron schedule) or locally via
  `make test-asan` / `make test-tsan`. It deliberately excludes the full AppKit/WebKit UI
  host, retains each `.xcresult`, and is **non-required**.
- **The release workflow refuses to publish an unvetted build.** `release.yml` runs
  `verify`, which requires this CI to have passed on the tagged commit, builds the signed,
  notarized DMG, and re-downloads it onto an independent QA runner (`candidate-qa`) before
  publishing the immutable GitHub release. The published bytes pass QA again (`published-qa`)
  before downstream distribution changes.
- **The release workflow builds on an image the matrix certifies.** The Apple build and QA
  jobs (`candidate`, `candidate-qa`, `published-qa`) run on the explicit `macos-26` label,
  the same Tahoe row `ci.yml` gates on, so a shipped DMG is never produced on a toolchain
  no lane has validated, while the orchestration and publication jobs (`verify`, `publish`,
  `distribute`) run on `ubuntu-latest` so they never hold macOS runners. `xcode-version`
  still resolves to the latest stable release and the image still receives rolling
  updates, which is why each macOS job records the exact macOS, Xcode, and Swift versions
  into its summary before building.

### Supported macOS matrix

`project.yml` remains the source of truth and sets the public deployment target to
macOS 15.0 Sequoia with `ARCHS: arm64`. Every app-owned target uses that same floor, and the
Homebrew cask declares `:sequoia` and `arch: :arm64` so unsupported installations fail
before launch. Sparkle's `generate_appcast` writes the same floor and the `arm64` hardware
requirement into the appcast, and `scripts/check-appcast-requirements.py` fails the release
if either is missing, so Intel Macs and macOS releases older than Sequoia stay on 1.3.0
instead of being offered an update they cannot open. Active runtime certification covers:

| Runtime | GitHub label | Required gates |
| --- | --- | --- |
| macOS 26 Tahoe | `macos-26` | Build, unit/integration, performance, golden rendering, full UI suite, strict visual tour |
| macOS 15 Sequoia | `macos-15` | Debug build and the suites covering the macOS 15 fallbacks (`Build & test · Sequoia 15`) |

It is a standard arm64 GitHub-hosted label. `setup-xcode` selects the newest stable
Xcode installed on the image, and the workflow logs the resolved versions instead of
assuming they match. Every job that builds gets both from one composite action,
`.github/actions/setup-macos-toolchain`, which also installs the pinned XcodeGen and,
where a job opts in, restores the SPM cache. Dependabot's `directory: /` covers only
`.github/workflows` and a root `action.yml`, so `.github/dependabot.yml` also lists
`/.github/actions/*`; without it the pins inside the action would stop being updated.
`fail-fast: false` ensures a failure on one OS row never cancels the
evidence from another. Artifact names include the row, such as `tahoe-26`, so
parallel matrix uploads never collide.

AVIF is shown and restored only when `CGImageDestinationCopyTypeIdentifiers()` reports
its writer; a host without it must omit AVIF from interactive pickers and return a typed
CLI error for an explicit AVIF request instead of a late generic render failure.

An unreleased future macOS major is not silently claimed as supported. Add its explicit
runner label to both matrices, obtain a green build/UI/visual run, and update this table
before calling that runtime certified.

The separate **Xcode 27 preview** workflow is a manual (`workflow_dispatch`, no cron), non-required early-warning
lane on GitHub's `xcode-27` preview image. That image pairs the preview Xcode/SDK with a
host macOS that GitHub has changed during the preview, so each run records the exact host
in its job summary. The lane runs lint, a Debug build, and unit tests only. The image cannot
compile Vision's on-device text-recognition model, so the unit step there skips the four
recognition cases and a separate step runs them and only warns; they still gate on
`macos-26`. It does not run on pull requests, does not publish, and is
not a claim of macOS 27 runtime support. Promote it to
the required compatibility matrix only after GitHub provides the corresponding macOS
runner as GA and the full runtime, UI, visual, performance, and clean-Mac evidence exists.

### Security-analysis lanes

Sanitizers are the repository's source-analysis lane, alongside the SSRF host policy and
its WebKit rule set, the secret scanner, and the coverage floor over critical logic.

CodeQL was removed in 1.2.2. It ran here for one release cycle and produced one alert in
that time, already fixed. Its Swift lane traced a full Xcode build on a hosted macOS
runner, which was bimodal: about 40 minutes when it finished, and an intermittent
extractor stall that only a timeout ended — 14 of the last 26 runs were killed that way.
It was never a required check, so the cost was paid without gating anything. Action
references remain immutable commit-SHA pins covered by Dependabot.

The sanitizer commands are also available locally:

```bash
make test-asan
make test-tsan
```

Each command retains a required result bundle (`build/asan.xcresult` or
`build/tsan.xcresult`, override with `RESULT_BUNDLE`). The same
`scripts/sanitizer-suites.json` manifest drives selection and the post-run execution
guard. The terminal suite belongs to `VitrineDomainTests`, not the hosted app bundle.
An empty selection, missing suite, skipped test/argument, non-passing expected test, or
recorded runtime warning (where non-fatal sanitizer reports land) fails the lane even if
Xcode reports success. The guard reads actual test identifiers
from `xcresulttool`, not compiler output or human-readable suite names, and writes
per-suite passing-test counts to the adjacent `.xcresult.execution.json` artifact.
`make sanitizer-check` exercises the guard's negative cases without requiring Xcode.

These are focused test-host runs, not replacements for `make test`, XCUITest, memory
journeys, or clean-Mac qualification. Address Sanitizer covers parsers, terminal state,
render budgets, bounded file input, redaction, and private-host rules. Thread Sanitizer
covers debouncing, callback-to-async waiters, cancellation, and repeated Web snapshot
journey orchestration. The hosted workflow runs only on manual `workflow_dispatch`, so
it cannot accidentally become a pull-request branch-protection requirement. Promote a
sanitizer lane to required CI only after at least four consecutive clean runs on the
same runner family complete without infrastructure-only flakes; expand its focused suite
when new non-UI concurrent or allocation-heavy components land.

### Unit-test lanes

`make test` is the default local feedback lane. It runs the complete Swift Testing
suite with coverage explicitly disabled, avoiding an Xcode 26 failure mode where the
test process finishes successfully but `xcodebuild` stalls while finalizing coverage.
This changes instrumentation only; it does not select or skip tests.

`make test-coverage` runs the same complete suite with coverage explicitly enabled.
CI invokes the same coverage gate through `make test-ci-coverage`, excluding only
PerformanceTests, GoldenImageTests, GoldenValidationTests and SocialCardGoldenTests.
Those run once in dedicated timing and visual lanes. Execution receipts require all
five coverage bundles and every dedicated suite, rejecting overlap or empty selection.
Timing explicitly disables coverage; strict visual comparison retains its qualified
platform and complete scenario inventory. Local full-suite commands remain unchanged.

The coverage lane always writes an `.xcresult` and passes its `xccov --json` report and raw line
archive through `scripts/check-coverage.py`; an absent, empty, or malformed report fails
the gate rather than becoming a best-effort warning. CI selects the committed baseline
for its OS row, retains failure bundles, and publishes per-target `xccov`
output in the job summary. The weighted coverage across the six production binaries —
`Vitrine.app`, `vitrine-cli`, `VitrineMenuBarHelper`, `libVitrineCLICore.a`,
`libVitrineDomain.a`, and `libVitrineRendering.a` — may not fall more than one percentage
point below the recorded baseline for that OS.

Each baseline in `scripts/coverage-baselines/` records the measurement it came from: the
revision, the CI run, the runner image, and the toolchain, alongside the covered and
executable line counts. It also records the target set it was measured over, and the
guard refuses a baseline whose set differs from its own — a baseline measured across
different binaries is not comparable to today's sum, so changing the set means
re-recording rather than reinterpreting the old number.

The instrumented app host runs without code-signing entitlements or App Sandbox only
inside `make test-coverage`. On privacy-hardened macOS hosts, `xcodebuild` otherwise may
be unable to retrieve its own raw profile from the app container, leaving an unreadable
coverage archive even though every test passed. These command-line overrides do not
change `project.yml`, Debug/Release product builds, packaged entitlements, or the tests
selected by the lane; they only make the local profile transport observable to Xcode.

The same guard requires at least 80% of changed executable lines in critical logic to be
covered. Its unit-coverage scope is all of `VitrineDomain/`; the `Editor`, `Export`,
`Models`, `Rendering`, `Support`, and `Terminal` folders of `VitrineRendering/`; the
`Models`, `CLI`, and `Pro` folders of `Vitrine/`; and the explicit non-visual
policy/renderer files in `Vitrine/WebRendering` named in `scripts/check-coverage.py`. SwiftUI/AppKit views and
window controllers are deliberately outside that calculation: XCUITest and the strict
visual tour protect those surfaces. Baselines live under
`scripts/coverage-baselines/`; they are GitHub-hosted runner baselines because WebKit
subprocess availability can change which qualification tests execute in a restricted
local environment. Update one only from a complete passing hosted run on the named
OS/toolchain, record its exact covered/executable counts, and pin the source revision.
For a local comparison, override `COVERAGE_BASELINE` with a same-environment baseline;
do not weaken the committed hosted threshold to accommodate a local skip. `make lint`
runs the parser's fast self-test, also available alone as `make coverage-check`. Keep
the lanes separate: local feedback must not depend on coverage finalization, and CI
coverage must not depend implicitly on the Xcode scheme default.

### Performance baselines

The build job also runs `make perf`. Each fixture's p95 is held to a soft target, which
annotates, and a hard ceiling, which fails. Neither sees a fixture that drifts from 180 ms to
290 ms under a 300 ms target. For that, CI compares each row's medians with
`scripts/perf-baselines/<platform>.json` through `scripts/check-perf.py`.

Shared runners vary by up to about 40% from one run to the next, and a slow machine slows
every scenario together. The comparison therefore scales the baseline by the run's overall
speed: the median of every scenario's measured-to-baseline ratio. It then annotates only a
scenario that is more than 1.5 times that expectation and at least 25 ms slower. Scenarios
under 5 ms are printed but not judged.

The rule was backtested on the 12 passing `main` runs a baseline was recorded from, holding
out each run in turn. Across both rows it raised 3 warnings in 24 runs, and 1 more in 6 pull
request runs outside the baseline. It flagged a single scenario that doubled 78% of the time.
Absolute thresholds raised 13 warnings on the same history. The comparison never fails the
job.

Record a baseline only from recent passing `main` runs on the named runner. Download each
run's `perf-measurements-<row>` artifact with `gh run download`, then pass the files to
`scripts/check-perf.py --record`, with one `--source` per file naming its run and commit:

```bash
python3 scripts/check-perf.py --record scripts/perf-baselines/tahoe.json \
  --platform "macOS 26 Tahoe" --runner-label macos-26 \
  --source "GitHub Actions run <id> at <sha>" … runs/*/tahoe-26/perf-measurements.jsonl
```

A new scenario is noted as unrecorded until it has run on `main` and a baseline includes it.
A renamed or removed scenario must leave the baseline too; `WorkflowConfigurationTests`
rejects a recorded scenario the suite no longer emits. `make perf-check`, part of
`make lint`, runs the comparison's self-test.

### Dynamic memory evidence

Run `make memory-smoke` before a release candidate and after changes to window,
renderer, observer, or asynchronous-task lifecycles. It runs the normal headless Debug
build, reusing Xcode's already-resolved exact package checkouts, then launches a selected
isolated journey under Apple's `leaks --atExit`. The five journeys cover repeated editor
snapshot rasterization; deterministic foreground-image import, decode, replacement, and
teardown; additional editor window open/render/close cycles; distinct real local-HTML
WebKit session captures; and large-document publish/render/teardown cycles above the
interactive-highlighting ceiling. The teardown-heavy journeys support 20-, 50-, and
100-iteration profiles. After every iteration returns to its baseline state, the app gives
deferred framework releases three bounded run-loop turns, each inside a fresh autorelease
pool, and records `TASK_VM_INFO.phys_footprint`. The report retains every sample plus full
and post-warm-up least-squares slopes; neither slope is an automatic ownership verdict.
Image, WebKit, and large-document journeys reject duplicate output, while window churn
requires a capture from the exact newly-opened editor. The image journey also removes its
synthetic temporary store before reporting completion. The raw journey-named memgraph,
full stack report, launch log, and a machine-readable summary are retained below
`build/memory-smoke/<timestamp>/`.

```bash
make memory-smoke

# Exercise distinct foreground-image imports, decodes, replacements, and teardown.
make memory-smoke MEMORY_JOURNEY=image-import-cycle

# Exercise one additional editor at a time through normal window teardown.
make memory-smoke MEMORY_JOURNEY=window-churn

# Exercise newly-created non-persistent WebKit sessions with local HTML only.
make memory-smoke MEMORY_JOURNEY=web-snapshot-cycle

# Exercise source documents above the interactive-highlighting ceiling.
make memory-smoke MEMORY_JOURNEY=large-document-cycle

# Override any journey with a bounded iteration count.
make memory-smoke MEMORY_JOURNEY=window-churn MEMORY_ITERATIONS=50

# Run editor, image, window, WebKit, and large-document journeys against one build.
make memory-smoke-all

# Run image, window, WebKit, and large-document lifecycle profiles at 20/50/100.
# This lane carries a larger capture timeout because `leaks` significantly slows the
# 100-iteration window and WebKit runs; sample/completion validation remains strict.
make memory-soak-matrix

# Compare counts and footprints only with an earlier run from the exact same clean
# commit, OS, architecture, Xcode, journey, and iteration count. The report marks any
# provenance drift instead of pretending the evidence is comparable.
make memory-smoke \
  MEMORY_JOURNEY=image-import-cycle \
  MEMORY_BASELINE=build/memory-smoke/<earlier-run>/report.json
```

This is deliberately an **evidence lane, not a zero-leak CI gate**. At-exit analysis
cannot detect every reachable retain cycle or prove a stable long-running footprint;
Apple frameworks can own reported roots; and a Vitrine frame only proves that the app
was on an allocation path, not that it owns the leaked object. Snapshot rasterization
also contributes to the peak footprint. Review the root stacks in `leaks.txt` and the
memgraph before classifying a regression. The command fails when the build, journey,
capture, or report is invalid, but it does not silently allowlist framework roots or
turn their mere presence into an app failure. Keep all generated evidence local and
untracked. Compare only repeated, same-provenance root, final footprint, or post-warm-up
slope growth. A single positive slope can reflect cache warm-up or allocator behavior;
investigate only growth that repeats across the 20/50/100 profiles on the same clean
commit, macOS, architecture, and Xcode. Do not change ownership based only on
allocation-path frames. The image journey deliberately uses local
bounded fixtures; it does not replace the unit coverage for oversized/corrupt inputs and
does not simulate an external item provider that never calls back. The local-HTML WebKit
journey measures the Vitrine host process rather than separate WebContent processes and
does not qualify public network capture. The window journey does not cover every
auxiliary window type. The large-document journey covers interactive fallback, not the
five-megabyte source-import ceiling.

### Running the UI tests

**The full UI suite (`make test-ui`) runs in CI every night, on manual runs and on each
version-bump push to `main`**, as the dedicated `UI tests` job in `ci.yml`, which compiles
and executes the tests. A pull request runs the same job with a selection (see *Pull
requests run a UI selection* above); `make test-ui TEST_UI_ONLY="Class/test …"` reproduces
it locally.
`make build-ui-tests` compiles them locally when automation permission is unavailable.
The `macos-26` Tahoe row must finish; the matrix does not cancel one runtime merely
because another failed.

Driving the menu-bar app through XCUIAutomation requires the macOS
"automation permission" — the interactive UI-automation consent that the first
local `make test-ui` prompts for; grant it once. GitHub-hosted macOS runners need
no prompt: the images are provisioned for headless UI automation
(`DevToolsSecurity --enable`, `automationmodetool
enable-automationmode-without-authentication`, SIP disabled — see
`images/macos/scripts/build/configure-machine.sh` in `actions/runner-images`),
verified empirically: the suite executes end to end, and the `macos-26` row captures
the authorization diagnostics. One sharp edge: `automationmodetool`
*reports* "Automation Mode is disabled" on that image even though automation
works, so the CI job records the authorization state as a diagnostic instead of
gating on it. When the job fails because the XCUITest session could not
initialize — a runner-image regression, which has happened before
(actions/runner-images#7621, #8546) — a dedicated step annotates the run as an
infrastructure failure rather than a product bug.

The documentation-package journey requires an actual usable 1280×800 viewport,
not a clamped approximation. Before running the UI suite, CI qualifies the display
using a public CoreGraphics session transaction (not an app-lifetime mode switch)
and independently checks AppKit's usable
frame in a fresh process. Mode switching is restricted to disposable GitHub-hosted
runners; local and self-hosted invocations are rejected. An unsupported display
fails the lane rather than skipping the journey. The `documentation-ui` artifact
contains its display receipt and both screenshots (light at the minimum window, dark
at 1280×800); missing or duplicate states fail evidence extraction. The same journey
prints per-phase timing markers; [docs/DOCUMENTATION-UI-PROFILING.md](DOCUMENTATION-UI-PROFILING.md)
explains how to summarize them without turning diagnostics into performance claims.

For local runs, keep Vitrine/XCTest frontmost while the suite is active. XCUITest
can report unrelated windows as "interrupting elements" (Slack, browsers, or an
IDE on another display) even when the app itself is healthy. If a local run fails
only with interrupting-window diagnostics, close or hide those windows and rerun
the focused test before treating it as a product regression.

Both `make test-ui` and `make test-visual` now inspect the process table before
deleting old result bundles or launching Xcode. An active macOS UI-test runner —
including a stale Vitrine runner or a runner from another checkout — fails the
preflight with its PID and executable name. Concurrent runners can steal focus and
TestManager ownership, so their failures are not trustworthy product evidence.
Finish or stop the existing suite explicitly, then rerun; the preflight never
terminates another process automatically. `make ui-test-preflight-check` exercises
the parser with deterministic fixtures and is part of `make lint`.

The suite launches the app in English. Spanish copy is pinned by `LocalizationTests`,
and the `en-XA` and right-to-left pseudolocale tests stress layout with longer strings
than any shipped translation.

**The display-geometry-sensitive tests run on CI too.** Editor journeys such as
`testEditorLaunchesWithPrimaryControls` assert toolbar hittability, which used to fail
on the runner's small 1024x768 virtual display: the editor's 1180-point default
window overhung the screen edges, leaving its trailing toolbar actions unhittable.
Off-screen recovery is unit-tested against a real window in `WindowPlacementTests`. The product now sizes
brand-new and recovered editor windows to fit the screen they open on
(`WindowFrameSolver`), so the suite passes on that display, and the tests
`XCTSkipUnless` (with an explanatory message) only when no display can hold the
editor's minimum supported window — smaller than anything CI uses. On a
hittability failure the tests attach the screen/window/element geometry plus the
accessibility hierarchy to the `.xcresult`. Should a future runner image shrink
the display again, individual tests can still be excluded with
`make test-ui TEST_UI_SKIP="<test> <test>"` — if you reintroduce that in `ci.yml`,
annotate every skipped test on every run so the skip stays visible.

Hosted virtualization can expose different screen coordinate spaces to the XCTest
process and the launched app. Product windows therefore size and clamp themselves only
against AppKit's own `NSScreen.visibleFrame`; transferring XCTest coordinates into the
app would mix incompatible spaces. Welcome accepts a compact width, while Recents uses
an adaptive in-content action bar so every action remains present when AppKit reports a
narrow logical display. Failure attachments include both AppKit and XCUIAutomation
geometry for diagnosis. Targeted UI selectors also choose a hittable match when AppKit
exposes one identifier on both a wrapper and its nested control, which keeps the same
assertions valid across accessibility-tree changes between macOS releases.

The release gate neither builds nor runs UI tests: `verify` requires the
`UI tests · Tahoe 26` and `Visual tour · Tahoe 26` checks to have passed on the tagged
commit, which `ci.yml` ran when that version-bump commit landed on `main`. Run `make test-ui` locally
before tagging if the release includes UI changes that never went through a PR.
Commits merged before the visual tour became its own job have no
`Visual tour · Tahoe 26` check, so tag only commits that ran the current CI.

### Running the strict visual tour

`make test-visual` runs the 53-state `ScreenshotTourUITests` catalog separately from
the ordinary UI smoke suite. Every state is a required `.xcresult` attachment: a
missing state, invalid or duplicate PNG, empty capture frame, source/manifest drift,
or a capture attempted while another application is frontmost fails the command.
The validator then exports stable filenames plus a dimension/hash manifest under
`build/screenshot-tour/`; the raw bundle remains at
`build/screenshot-tour.xcresult` for offline diagnostics. The tour also attaches the
confidential-clipboard Settings states outside the strict manifest; CI publishes them
as the `clipboard-privacy-ui` artifact.

CI runs this gate every night, on manual runs, on each version-bump push to `main`, and on
pull requests that touch the tour or shared UI-test code, and uploads the friendly evidence
even on success. For a local run, keep Vitrine frontmost and avoid launching
other applications until the tour finishes. This is intentional: visual evidence
that contains an interrupting browser, terminal, or IDE must fail rather than be
mistaken for a valid Vitrine screenshot.

## Signing, notarization & Gatekeeper

Outside the Mac App Store, modern macOS expects a direct download to be **Developer
ID-signed and notarized**, or Gatekeeper blocks first launch. `scripts/build-dmg.sh`
does all of it and degrades gracefully: with no signing identity it still produces an
**unsigned, ad-hoc DMG** for local development. **That unsigned path is for
development only and is never production-ready** — the script prints exactly that and
Gatekeeper rejects the artifact.

What the script does for a signed build:

Before either the signed or unsigned path can create a DMG, the script builds for a
generic macOS destination with `ONLY_ACTIVE_ARCH=NO` and `ARCHS=arm64`. It
then enumerates **every executable Mach-O payload** in the app with `lipo -archs` and requires
arm64. This includes the embedded CLI, menu-bar helper, frameworks, and XPC services;
checking only the outer executable would miss a nested payload built for another
architecture. A missing arm64 slice stops before signing or notarization.

1. **Signs** the already-verified app with the Developer ID Application identity.
2. **Keeps the hardened runtime on** (`ENABLE_HARDENED_RUNTIME=YES`, set in
   `project.yml` and re-asserted on the signed build) — required for notarization.
3. **Requests secure code-signing timestamps** (`OTHER_CODE_SIGN_FLAGS=--timestamp`)
   for the signed Xcode build. Apple notarization requires a secure timestamp; a
   headless build that signs with `--timestamp=none` can pass local `codesign`
   verification and still be rejected by the notary service.
4. **Repairs distribution-only signing gaps** from the direct build path: disables
   Xcode's base entitlement injection (`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`) so
   `com.apple.security.get-task-allow` cannot leak into the app, explicitly signs the
   embedded CLI and the paint-only menu-bar helper (preserving the helper's sandbox
   inheritance entitlements), then re-signs Sparkle's nested helpers (`Installer.xpc`,
   `Downloader.xpc`,
   `Autoupdate`, and `Updater.app`) with Developer ID + timestamp before re-sealing
   the outer app. This mirrors the work Xcode Archive/Export normally does; do not
   use `--deep` for this Sparkle repair because the helpers have different
   entitlement requirements.
5. **Verifies** the signature with `codesign --verify --deep --strict --verbose=2`.
6. **Notarizes** with `notarytool` (App Store Connect API key **or** Apple ID
   credentials — see below), then **staples** the ticket to the app, signs the DMG,
   and staples the DMG too so first launch validates offline.
7. **Assesses Gatekeeper** with `spctl -a -vv` on the app and the DMG.

If Apple returns anything other than `Accepted`, the script now fetches and prints the
structured `notarytool log` before it tries to staple. That log is the source of truth
for signing defects; a stapler-only `Record not found` error just means there was no
accepted ticket to attach.

### Credentials (repository secrets)

Local `build-dmg.sh` runs may omit credentials and produce an explicitly unsigned
development artifact. A tag candidate is different: the workflow requires Developer ID
signing, PRO and Sparkle keys, and one complete notarization credential style before it
builds. The App Store Connect API key is preferred for CI (no app-specific password) and
wins when both styles are configured.

| Secret | Purpose |
| --- | --- |
| `MACOS_CODE_SIGN_IDENTITY` | Developer ID Application identity name (enables signing) |
| `MACOS_CERTIFICATE_P12` | Base64-encoded `.p12` export of the Developer ID cert + key |
| `MACOS_CERTIFICATE_PASSWORD` | Export password for that `.p12` |
| `MACOS_NOTARY_TEAM_ID` | Developer Team ID (also used as `DEVELOPMENT_TEAM`) |

App Store Connect API key (preferred for CI):

| Secret | Purpose |
| --- | --- |
| `MACOS_NOTARY_KEY_P8` | Base64-encoded `.p8` private key |
| `MACOS_NOTARY_KEY_ID` | API Key ID |
| `MACOS_NOTARY_KEY_ISSUER_ID` | Issuer ID for the key |

Apple ID style (fallback):

| Secret | Purpose |
| --- | --- |
| `MACOS_NOTARY_APPLE_ID` | Apple ID for `notarytool` |
| `MACOS_NOTARY_PASSWORD` | App-specific password |
| `MACOS_NOTARY_TEAM_ID` | Developer Team ID |

PRO direct-download activation:

| Secret | Purpose |
| --- | --- |
| `VITRINE_LICENSE_SIGNING_KEY` | Base64 of the 32-byte Ed25519 **private** signing key. Injected into the DMG's `VitrineLicenseSigningKey` Info.plist value (via `project.yml`) so the released build can mint + sign activation tokens. Unset → the build can't mint a token and PRO stays inert (a fork or PR build never gets it). The matching **public** key is committed in `LicenseVerifier.embedded`. See [`ACTIVATION.md`](ACTIVATION.md). |

Set it once from the key you generated for the keypair (keep the private half in your
login Keychain, never in the repo):

```bash
gh secret set VITRINE_LICENSE_SIGNING_KEY --repo johnny4young/vitrine \
  --body "$(security find-generic-password -s vitrine-license-key -w)"
```

The release workflow imports `MACOS_CERTIFICATE_P12` into a temporary runner keychain
before building (the **Import Developer ID certificate** step), and stages
`MACOS_NOTARY_KEY_P8` to a file (the **Stage App Store Connect API key** step). A missing
certificate, signing identity, Sparkle signer, PRO signer, Team ID, or complete notary
credential set makes the tag run fail; an unsigned candidate can never become promotable.
`TAP_DEPLOY_KEY`, `CLOUDFLARE_API_TOKEN`, and `CLOUDFLARE_ACCOUNT_ID` are checked before
`publish` creates the immutable release, preventing a known-missing distribution
credential from creating immediate channel drift.

### Local dry run (unsigned)

```bash
VERSION=0.1.0 ./scripts/build-dmg.sh
# → dist/Vitrine-0.1.0.dmg  (UNSIGNED — development only, not production-ready)
```

### Local dry run (signed, once you hold a Developer ID)

```bash
CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
MACOS_NOTARY_KEY_P8="$HOME/keys/AuthKey_XXXX.p8" \
MACOS_NOTARY_KEY_ID="XXXXXXXXXX" \
MACOS_NOTARY_KEY_ISSUER_ID="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" \
VERSION=0.1.0 ./scripts/build-dmg.sh
```

### Verifying a downloaded artifact

The script runs these automatically; you can re-run them on any built artifact:

```bash
APP=build/Build/Products/Release/Vitrine.app   # build-dmg.sh leaves the app here
codesign --verify --deep --strict --verbose=2 "$APP"
spctl -a -vv "$APP"                            # "accepted … Notarized Developer ID"
spctl -a -vv -t open --context context:primary-signature dist/Vitrine-0.1.0.dmg
xcrun stapler validate "$APP"
```

## Homebrew cask

The goal is a reliable `brew install --cask johnny4young/tap/vitrine`.

There are two copies of the cask, and the distinction matters:

- **`packaging/Casks/vitrine.rb`** (this repo) is the **source template**. It is the
  single place to evolve the stanzas (name, desc, homepage, URL pattern, livecheck,
  `depends_on`, the `app` artifact, the `binary` stanza that puts the embedded
  `vitrine` CLI on PATH, and the `zap` cleanup). It carries a
  **placeholder `sha256`** (all zeros) so it stays valid for `brew style`/`brew audit`
  without claiming to match any real DMG.

  > The `binary` stanza points at `Contents/MacOS/vitrine-cli` (named so it
  > cannot collide with the `Vitrine` app executable on case-insensitive APFS;
  > `target:` surfaces it on PATH as `vitrine`). The app target's post-build script
  > embeds it and `build-dmg.sh` signs it.
- **`Casks/vitrine.rb`** in the tap (`johnny4young/homebrew-tap`) is what users install.
  It is this template with `version` bumped and `sha256` set to the **published DMG's**
  checksum.

### What the release workflow stores for you

`release.yml`'s **Compute and store DMG SHA-256** step runs right after the DMG is
built. It:

- computes the DMG SHA-256 and **prints** it to the run's job summary (visible from the
  Actions run page, no download needed);
- **stores** it as a `Vitrine-<version>.dmg.sha256` sidecar, attached to the GitHub
  release alongside the DMG; the sidecar names only the DMG basename, so downloading
  both files into one directory and running `shasum -a 256 -c *.dmg.sha256` works
  without recreating the workflow's `dist/` path; and
- writes a ready-to-paste `vitrine-cask-update.txt` (the exact `version "…"` and
  `sha256 "…"` lines), also attached to the release.

So the checksum is never hand-copied off a terminal: it lives on the release.

### Updating the cask in the tap — automated

`release.yml`'s **Update the Homebrew tap cask** step runs only after the public
release has been downloaded on a fresh runner, matched to the approved candidate
SHA-256, and passed release QA again. It regenerates the cask from this repo's template
(header comment stripped, `version`/`sha256` substituted from the vetted DMG) and pushes
it straight to `johnny4young/homebrew-tap`. It authenticates with the
`TAP_DEPLOY_KEY` repo secret — a **write-enabled deploy key on the tap** (the
default `GITHUB_TOKEN` cannot reach other repositories). To rotate it:

```bash
ssh-keygen -t ed25519 -C "vitrine-release-tap-updater" -f tap_deploy_key -N ""
gh api -X POST repos/johnny4young/homebrew-tap/keys \
  -f title="vitrine release tap updater" -f key="$(cat tap_deploy_key.pub)" -F read_only=false
gh secret set TAP_DEPLOY_KEY --repo johnny4young/vitrine < tap_deploy_key
rm tap_deploy_key tap_deploy_key.pub
```

The `publish` job checks this secret before creating the immutable GitHub release. Missing
credentials fail closed; do not bypass the check to publish a knowingly inconsistent
release.

### Repairing the cask in the tap (incident fallback)

If the authenticated tap push fails unexpectedly after public release QA, open a PR against
`johnny4young/homebrew-tap`:

1. In the tap's `Casks/vitrine.rb`, paste the two lines from the release's
   `vitrine-cask-update.txt` (or copy them from the run summary) — i.e. set `version`
   to the new release and `sha256` to the published DMG's checksum. Keep every other
   stanza in sync with this repo's `packaging/Casks/vitrine.rb`.
2. Audit it strictly **in the tap** (this is where audit runs — by cask name, not by
   path):

   ```bash
   brew audit --cask --strict johnny4young/tap/vitrine
   brew style johnny4young/tap/vitrine
   ```
3. Smoke-test install and uninstall on a clean, compatible Mac (one without the repo or
   DerivedData):

   ```bash
   brew install --cask johnny4young/tap/vitrine
   open -a Vitrine                       # menu-bar app launches, no Dock icon
   brew uninstall --cask johnny4young/tap/vitrine
   ```
4. Merge the tap PR. `brew install --cask johnny4young/tap/vitrine` now resolves to the
   new version.

### Livecheck

The cask configures `livecheck` against the GitHub releases page
(`strategy :github_latest`), since a stable release-URL pattern exists. That lets
`brew livecheck vitrine` and Homebrew's automation detect when a newer tag is published.

### Auditing the template locally

`brew audit`/`brew style` operate on a cask **name in a tap**, not a loose file path, so
to audit this repo's template before it reaches the tap, drop it into a throwaway local
tap first:

```bash
TAP="$(brew --repository)/Library/Taps/johnny4young/homebrew-vitrinedev"
mkdir -p "$TAP/Casks" && cp packaging/Casks/vitrine.rb "$TAP/Casks/"
brew style packaging/Casks/vitrine.rb
brew audit --cask --strict johnny4young/vitrinedev/vitrine   # offline: stanza checks
rm -rf "$TAP"
```

The offline audit checks the stanzas. An `--online` audit additionally downloads the
DMG, so it only passes once a real release with a matching checksum exists.

## Release notes (What's New)

Release notes are bundled in the app and surface as a version-aware "What's New"
window, so they ship offline with the binary. They live in the repo at
`Vitrine/Help/ReleaseNotes.swift`.

For each release, add a `ReleaseNote` entry to `ReleaseNotes.all`, **newest first**:

```swift
ReleaseNote(
    version: "0.2.0",                 // must match MARKETING_VERSION
    headline: "One-line summary",
    ledHighlights: [
        "Bold phrase.": "A short, user-facing sentence per notable change.",
    ])
```

The window opens each highlight with its bold phrase, so readers can scan the release.
Each phrase ends with a period and runs to at most 5 words, in English and Spanish.
Translate both the phrase and the sentence in `Localizable.xcstrings`, marking new keys
`"extractionState" : "manual"`. `HelpTests` fails a newest note that breaks these rules.

The `version` string must match the `MARKETING_VERSION` you bump in `project.yml`.
What's New appears once when the bundled version is newer than the version the user
last saw, and never on a clean first run (onboarding owns that). Keep `docs/HELP.md`
in step if the change also affects in-app Help.

## Changelog (CHANGELOG.md)

`CHANGELOG.md` at the repo root is the full, developer-facing history, in
[Keep a Changelog](https://keepachangelog.com) form — the granular record behind the
curated in-app notes above. During development, add a bullet under `## [Unreleased]`
(categorized `Added` / `Changed` / `Fixed` / `Removed` / `Security`) whenever a notable
change lands.

At release time:

1. Rename `## [Unreleased]` to `## [x.y.z] - YYYY-MM-DD`, and add a fresh empty
   `## [Unreleased]` above it.
2. Update the link references at the bottom of the file (the `[Unreleased]` compare and a
   new `[x.y.z]` compare line).
3. Curate the top few entries into the new `ReleaseNote` (above).

`make changelog-check` asserts the newest `## [x.y.z]` equals `MARKETING_VERSION` and
that an `[Unreleased]` section still exists, and the `AppStoreReadinessTests` suite pins
the changelog's newest version to both `MARKETING_VERSION` and `ReleaseNotes.latest` — so
the three can never drift. The immutable body is extracted from that version's complete
section in `CHANGELOG.md` and copied into the GitHub Release before publishing. The
extraction fails closed when the section is missing or empty because GitHub immutable
release notes cannot be edited after publication.

## Auto-update (Sparkle)

The **direct-download** build updates itself with [Sparkle](https://sparkle-project.org):
it checks a signed EdDSA appcast and installs the next build without a manual reinstall.
The **Mac App Store** build excludes Sparkle entirely (the App Store owns its own update
mechanism, and a third-party updater is disallowed there) — see
[App Store build excludes Sparkle](#app-store-build-excludes-sparkle) below.

### How it is wired

- **Local binary framework.** `Sparkle` (2.x) is fetched and checksum-verified by
  `scripts/fetch-sparkle.sh` into `Vendor/Sparkle.framework`, then embedded by
  `project.yml` with `embed: true`. This avoids the SPM binary-artifact resolution
  hangs seen on cold GitHub-hosted runners while still shipping Sparkle's
  Installer/Downloader XPC services inside the DMG's app bundle.
- **Compilation gate.** Every Sparkle call site is behind `#if VITRINE_DIRECT_DOWNLOAD`.
  The normal build sets that flag (`SWIFT_ACTIVE_COMPILATION_CONDITIONS` in `project.yml`),
  so the DMG includes Sparkle and a user-visible **Check for Updates…** command (App menu).
  `Vitrine/Updates/SoftwareUpdater.swift` owns the integration.
- **Feed + key in `Info.plist`.** `SUFeedURL` points at the signed appcast on GitHub Pages
  (`https://johnny4young.github.io/vitrine/appcast.xml`); `SUPublicEDKey` is the EdDSA public
  key Sparkle verifies every download against.
- **Direct-download entitlements.** The DMG signs with
  `Vitrine/Resources/Vitrine.DirectDownload.entitlements`, the minimal set **plus**
  `com.apple.security.network.client` (so Sparkle can download) and the two Sparkle XPC
  `mach-lookup` exceptions. `scripts/build-dmg.sh` selects this file via
  `CODE_SIGN_ENTITLEMENTS`. The default and App Store builds keep the minimal
  `Vitrine.entitlements` (no network, no Sparkle), so the local rendering "no network" posture in
  [`docs/PERMISSIONS.md`](PERMISSIONS.md) is unchanged.
- **Sandboxed installer service.** `Info.plist` sets
  `SUEnableInstallerLauncherService = YES`, which Sparkle requires for every sandboxed host.
  `Installer.xpc` remains inside `Sparkle.framework`; do not copy or rename it. The app already
  owns `com.apple.security.network.client`, so `SUEnableDownloaderService` stays disabled.
  `scripts/build-dmg.sh` rejects a packaged app unless the final Info.plist, embedded service,
  and expanded `-spks` / `-spki` mach-lookup entitlements agree.
- **No analytics.** Sparkle's optional system profiling is off (`SUEnableSystemProfiling`
  is `NO`, and no profiling delegate is installed), so an update check sends only the
  requests needed to fetch the appcast and the chosen download — no telemetry.

### Generating the EdDSA signing keys (once)

Generate the key pair with Sparkle's `generate_keys` tool. The **private** key is stored in
your login Keychain and **must never be committed**; the **public** key goes in `Info.plist`.

```bash
# From Sparkle's binary tools (download the Sparkle-<version>.tar.xz release):
./bin/generate_keys
# → prints the public key and stores the private key in the Keychain.
```

Then:

1. Paste the printed public key into `Vitrine/Resources/Info.plist` under `SUPublicEDKey`
   (replacing the `REPLACE_WITH_SPARKLE_EDDSA_PUBLIC_KEY` placeholder).
2. Export the private key for CI and store it as the `SPARKLE_EDDSA_PRIVATE_KEY`
   **repository secret** (the appcast step reads it; it never leaves the secret):

   ```bash
   ./bin/generate_keys -x sparkle_private_key.pem   # export the private key…
   gh secret set SPARKLE_EDDSA_PRIVATE_KEY < sparkle_private_key.pem
   rm sparkle_private_key.pem                        # …then delete the local copy.
   ```

Losing the private key means you can no longer sign updates the installed base will accept,
so back it up securely (e.g. a password manager), exactly like the Developer ID certificate.

### Appcast published with each release

`release.yml`'s **Generate signed Sparkle appcast** step runs while building the private
candidate. `SPARKLE_EDDSA_PRIVATE_KEY` is mandatory for tag runs; a candidate without a
signed update path is rejected rather than published in a degraded state. The step:

- signs the DMG with Sparkle's EdDSA tooling and runs `generate_appcast` over `dist/` to
  produce a signed `appcast.xml`, with each item's download URL pointing at the release's
  DMG asset;
- stores `appcast.xml` inside the candidate artifact alongside the DMG;
- attaches that exact file when publishing the immutable GitHub release; and
- deploys it to **GitHub Pages** only after the public DMG passes post-upload QA.

The feed reaches Macs gradually. `PHASED_ROLLOUT_INTERVAL` in that step is 86400 seconds,
and Sparkle puts each Mac in one of seven groups: the first can update at once, and one more
group opens each day until the last on day 6, counted from the item's `pubDate`. Only
automatic checks wait. **Check for Updates…**, Homebrew and manual downloads get the version
at once, and `IMMEDIATE_ROLLOUT_VERSION` skips the phases for the one version it names.

A new release has its own phases and does not interrupt the earlier ones.
`generate_appcast` adds it to the live feed, and Sparkle offers each Mac the newest version
open to its group, so an urgent fix stays available while the next release is phased. An
urgent release does not read the live feed: its feed holds only that version.
`scripts/check-appcast-requirements.py` checks every item before anything is published and
accepts only what a release writes today, so a new `generate_appcast` option or release-notes
file needs a change there too.

**When the feed check fails.** A phased release stops if the live feed cannot be read or does
not offer the latest GitHub release yet. Nothing is public at that point.

- The previous release has just finished: Pages may serve the old feed for 10 minutes. Wait,
  then `gh run rerun <run-id> --failed`.
- The live feed is broken or incomplete: run the latest release's distribution job again with
  the commands of *Stopping a bad rollout* and its tag; they also find a failed or
  cancelled run. If the job was skipped because an earlier one failed, use
  `gh run rerun <run-id> --failed` on that run. If the job had already uploaded its Pages
  artifact, wait until that run is a day old. Then re-run this release's failed job.
- The previous release was stopped, or its feed cannot be restored: this release must be
  urgent. Delete its tag, which has no release yet, set `IMMEDIATE_ROLLOUT_VERSION` in a new
  pull request, and tag that commit.

The marketing site is **not** on GitHub Pages. Its Astro source lives in [`site/`](../site/)
and deploys to **Cloudflare Pages** (project `vitrine-web`, canonical domain
<https://vitrineframe.app>) through `deploy-site.yml`. The site does not wait for a
release: every push to `main`, a manual dispatch, and the release workflow validate the
site and then deploy `main`'s tip. Site copy may describe work that has not shipped yet.

The site's version comes from the newest published release, not from `project.yml`.
[`scripts/site-deploy-decision.sh`](../scripts/site-deploy-decision.sh) reads
`releases/latest` and passes it to the build as `SITE_RELEASED_VERSION`; local and
pull-request builds fall back to `project.yml`. The structured-data `softwareVersion` and
the RSS feed use that version and older `CHANGELOG.md` sections only. The homepage "What's
new" section and its navigation link render only when the release highlights in
`Commercial.astro` name that version, so highlights written by a version bump stay hidden
until the release is public.

The same script keeps production unchanged when the run's commit is no longer `main`'s
tip, so a re-run or queued run cannot roll production back; the run for the newer commit
owns production. A failed GitHub API call, a missing or malformed latest release, or an
unreadable `origin` fails the job rather than deploying. Push and release deploys use
separate concurrency groups, so a queued push run never cancels the release's call.

The GitHub Release is public from the `publish` job, before published QA and distribution
finish. A push to `main` in that window shows the new version and its highlights, as the
download button, which reads the latest release in the browser, already does. This window
is accepted.

After public-artifact QA and downstream distribution, the release workflow calls the
reusable deploy, which redeploys `main` so the new version and its highlights appear. That
direct call is deliberate: a release created with `GITHUB_TOKEN` does not emit another
workflow run, and an independent release event would bypass the required ordering. The
locked local Wrangler dependency consumes the `CLOUDFLARE_API_TOKEN` /
`CLOUDFLARE_ACCOUNT_ID` secrets; an eligible production deployment fails rather than
silently skipping when either credential is absent.

GitHub Pages serves only the appcast plus a redirect stub from the legacy
`johnny4young.github.io/vitrine/` URL to the custom domain. The Cloudflare Pages project is
created once with `cd site && npm exec -- wrangler pages project create vitrine-web
--production-branch=main`.

So a single tag push builds, verifies, publishes the DMG, and refreshes the feed the
installed base updates from. Sparkle compares appcast entries to the
installed bundle's `CFBundleVersion`, so remember to bump `CURRENT_PROJECT_VERSION` (and
`MARKETING_VERSION`) in `project.yml` for every release, or Sparkle will not see the new
build as newer.

### Stopping a bad rollout

1. **Pause (optional).** Once the bad release's run has finished, run the previous release's
   distribution job again. It serves the previous feed and Homebrew cask. Never do this once
   the fix is tagged, because it would replace the fix with the older feed:

   ```bash
   run="$(gh run list --workflow release.yml --event push --branch vPREVIOUS --limit 1 \
     --json databaseId --jq '.[0].databaseId')"
   job="$(gh run view "$run" --json jobs \
     --jq '.jobs[] | select(.name | startswith("Publish Homebrew, Sparkle feed")) | .databaseId')"
   gh run rerun --job "$job"
   ```

   This path has not been exercised yet. It should work from about one day to 30 days after
   the previous release's run: before that, the run still holds its first Pages artifact and
   a second one makes the deployment fail; after that, GitHub does not allow the re-run.
   Outside that window, or if it fails, go straight to the fix. Check the result with the
   feed command of *Routine release* step 7, allowing some minutes for the Pages cache.

   If the report was a false alarm, run the same job of the current release again once its
   run is more than a day old. The phases kept counting meanwhile.
2. **Fix.** Ship a patch release with `IMMEDIATE_ROLLOUT_VERSION` set. If the cause is
   unknown, ship the previous code with a higher version and build. Only this repairs the
   Macs that already updated, because Sparkle never installs an older build. A phased patch
   is not enough: without a pause, the feed keeps offering the bad version to the groups that
   wait for the patch.

A pause does not remove the bad version: an update that a Mac already downloaded may still
install, and the GitHub release still offers it.

### Reaching hosts whose updater cannot install

Builds before the one that added `SUEnableInstallerLauncherService` to `Info.plist` cannot
install an update at all. They are sandboxed but never opted into Sparkle's Installer XPC
service, so Sparkle falls back to submitting a privileged installer job, the sandbox denies
it (`errAuthorizationDenied`), and the user gets *"An error occurred while launching the
installer."* every time.

Shipping the fix does not repair them: the updater doing the work is the broken one already
on disk. What those builds can still do is fetch the appcast and show an alert. So after
`generate_appcast` runs, `release.yml` calls
[`scripts/mark-informational-update.py`](../scripts/mark-informational-update.py), which adds

```xml
<sparkle:informationalUpdate><sparkle:belowVersion>34</sparkle:belowVersion></sparkle:informationalUpdate>
```

to every entry. Those hosts then get a **download link** instead of an install that is
guaranteed to fail; hosts at or above that build are unaffected and keep updating in place.

The bound is compared against the host's `CFBundleVersion`, so it is a **build number**, not
a marketing version. It records when the updater started working and must not be raised to
track the current release — lowering or removing it silently strands everyone still running
one of those builds. `make lint` runs the script's `--self-test`, and
`SoftwareUpdateChannelTests` asserts the release applies it *before* staging the appcast for
Pages (otherwise the feed the installed base polls is the unmarked copy).

Retire it only once the affected builds are gone from the installed base — the DMG download
counts on those releases are the evidence for that, not a guess.

### Testing an update from N to N+1

1. Install the currently published version *N* from its real DMG; do not substitute a
   local build for the updater users actually have.
2. Tag and publish *N+1*. The release workflow publishes the vetted DMG, verifies its
   public bytes, then deploys the signed production appcast.
3. Immediately launch installed *N* and choose **Check for Updates…** — Sparkle should find *N+1*,
   verify its EdDSA signature against `SUPublicEDKey`, and offer **Install Update**. This
   manual check ignores the rollout phases.
4. Click **Install Update** and require the app to relaunch on *N+1* with no installer or
   authorization error. Detecting and downloading the update is not a pass: this checks the
   complete sandboxed Installer Launcher journey.

A download whose signature does not verify is rejected, which is the man-in-the-middle
protection. Record the installed source/candidate versions and the final relaunched version in
the QA log. This exact production-feed journey necessarily happens immediately after publication:
version *N* cannot download an asset or appcast that is not yet public. Candidate QA therefore
proves signing, notarization, embedded Installer XPC, entitlements, and launch behavior before
publication; the real *N*→*N+1* feed/install check is the final distribution audit. If it fails,
stop announcements and channel expansion, diagnose from the retained candidate/public evidence,
and publish a corrective patch — never rewrite the immutable release.

### App Store build excludes Sparkle

The optional Mac App Store build removes `VITRINE_DIRECT_DOWNLOAD` from
`SWIFT_ACTIVE_COMPILATION_CONDITIONS` and **strips the Sparkle framework** from the bundle
before archiving (see `.github/workflows/appstore.yml` and
[`docs/APP-STORE.md`](APP-STORE.md)). With the flag absent, `SoftwareUpdater.isSupported`
is `false`, the **Check for Updates…** command is not added to the menu, and no Sparkle code
runs. The App Store entitlements (`Vitrine.entitlements`) stay network-free, so that channel
keeps the documented "no network" posture.

## Visual review — the launch gallery

Vitrine ships with generated design-QA evidence: a launch gallery of representative
screenshots rendered by the app itself, committed under `Tests/Fixtures/Samples/`.
Before tagging:

1. If any visual change landed this cycle, re-run `make gallery` and review the
   `Tests/Fixtures/Samples/` diff (the regenerated PNGs + manifest).
2. Open the committed gallery and confirm every category — languages, themes, social
   presets, transparent backgrounds, and the accessibility/high-contrast sample —
   still looks correct (no regressions in chrome, padding, syntax colors, or alpha).

See [DESIGN-QA.md](DESIGN-QA.md) for what the gallery covers and how it is enforced.

## Release artifact QA — the clean-Mac checklist

Local debug success is not distribution success. A build that launches fine from
DerivedData on the developer's machine can still be rejected by Gatekeeper, ship an
unsigned bundle, or regress a runtime feature on a user's Mac. When running manual QA on
demand (before or after a release), verify the signed DMG on a **clean, compatible Mac** — one
that has never had this repository or any DerivedData on it (a spare machine, a fresh VM,
or a freshly created user account). That is the environment a user installs into, and
the only place this check is meaningful.

`scripts/qa-release.sh` drives it. The script is deliberately self-contained: it needs
only the artifact and the stock macOS command-line tools (`codesign`, `spctl`,
`stapler`, `hdiutil`, `plutil`, `lipo`, `base64`, `sw_vers`, `uname`, `stat`), so it can run
without the repository. `scripts/build-qa-handoff.sh` can also package a checksummed
`Vitrine-<version>-qa-handoff.zip` (DMG, checksum, SBOM, appcast, cask update, release notes,
QA script, real-WebKit fixtures, and structured log template) on demand for external clean-Mac
qualification. In CI, `candidate-qa` runs the automated suite on a fresh runner before
publication and `published-qa` downloads and validates the public bytes once more before
downstream channels move.

```bash
# On each clean Mac, after extracting the candidate handoff ZIP:
cd Vitrine-1.2.1-qa-handoff
shasum -a 256 -c SHA256SUMS
./qa-release.sh Vitrine-1.2.1.dmg
# or, against an already-extracted app:
./qa-release.sh /Applications/Vitrine.app
# with no argument it auto-detects the newest dist/*.dmg.
```

**What it records.** Every run prints a QA environment header so a pass or fail is tied
to a known machine and artifact: the **macOS version**, the hardware **architecture**
(`uname -m`), the artifact's **app version** (`CFBundleShortVersionString` +
`CFBundleVersion`), the bundle identifier, and the **signing identity** (the Developer
ID `Authority`, or a clear "unsigned/ad-hoc" marker). Capture that header in the
release QA log.

**What it checks automatically.** The signing/notarization assessment a user's
Gatekeeper runs at first launch, plus a bundle sanity check — on both the DMG and the
app inside it: `codesign --verify --deep --strict`, the hardened-runtime flag, `spctl
-a` (Gatekeeper validation), `stapler validate` (so first launch works offline), and
`plutil` Info.plist validation (including `LSUIElement`, the no-Dock-icon marker).
It also requires the embedded `VitrineMenuBarHelper` executable and proves that its
signature binds the stable `com.johnny4young.vitrine.menubar-helper` identifier and
retains `com.apple.security.app-sandbox` plus
`com.apple.security.inherit`. It enumerates every executable Mach-O in the downloaded app with
`lipo -archs` and rejects the artifact if the app, embedded CLI, helper, framework, or
XPC service lacks arm64. For the direct-download PRO channel, it additionally
requires `VitrineLicenseSigningKey` to exist and decode to exactly 32 bytes. That check
uses private mode-`0600` temporary files and reports only pass/fail — it never prints the
embedded private key. The same artifact check requires
`SUEnableInstallerLauncherService = YES`, an embedded Sparkle `Installer.xpc`, and final
`network.client` plus matching `-spks` / `-spki` entitlements; it rejects the unnecessary
Downloader service because this app already has direct network access.

**App bug vs. signing failure.** A failed check is classified and the **exit code says
which class** it is, because the two have completely different owners and fixes:

- exit `3` — an **app / packaging** problem (missing or malformed bundle, bad
  `Info.plist`, missing `LSUIElement`): fix the app, not the pipeline.
- exit `2` — a **signing / notarization** failure (broken signature, hardened runtime
  off, Gatekeeper rejection, missing staple): fix the certificate, notarization, or
  stapling — never the code.
- exit `0` — every automated check passed; now walk the manual checklist.
- exit `1` — the artifact could not be found or mounted (usage/environment error).

An **unsigned local dev DMG** exits with signing status `2`: it is expected to be
rejected by Gatekeeper and is **never production-ready**. `build-dmg.sh` still permits
unsigned local packaging, but release QA deliberately cannot report that artifact as a
successful distribution candidate.

**The manual checklist** (the script prints it; no headless check can prove these
interactive behaviors — walk each on the clean Mac and record pass/fail per release):

1. **DMG opens** — double-clicking the `.dmg` shows the volume window.
2. **Drag to Applications** — drag `Vitrine.app` onto the Applications alias.
3. **First launch** — opening it from `/Applications` launches past Gatekeeper with no
   "unidentified developer" block (requires a signed + notarized build).
4. **Gatekeeper** — no "developer cannot be verified" dialog on first launch.
5. **Menu-bar icon** — the Vitrine icon appears in the menu bar.
6. **No Dock icon** — Vitrine shows no Dock icon and no Cmd-Tab entry (`LSUIElement`).
7. **Quick capture** — Quick Capture renders the clipboard/selection to an image.
8. **Editor export** — the editor exports a PNG that opens and looks correct.
9. **Settings** — Settings panes load and a changed setting persists across relaunch.
10. **Launch at login** — toggling it on auto-starts Vitrine after a re-login/reboot;
    toggling it off stops that.
11. **PRO activation** — while online, open a PRO-gated action, paste the dedicated live
    QA license into the masked field, activate, and confirm the sheet closes and PRO
    unlocks. Never put the raw license key in a screenshot, shell history, or QA log.
12. **Offline relaunch** — quit, disconnect every network interface, relaunch, and confirm
    PRO remains unlocked and a PRO-only multi-size export succeeds.
13. **PRO CLI** — still offline, run the bundled `vitrine-cli multi-size` path and confirm
    it writes the requested images. This proves the separate process accepts the app's
    signed token; a basic render is not sufficient because basic terminal capture may be
    free in a later tier contract.
14. **Token permissions** — without reading or printing it, confirm the non-empty
    `pro-license.token` mirror has POSIX mode exactly `0600`.
15. **N to N+1 update** — install the previous direct-download release in a disposable QA
    location, choose **Check for Updates…**, click **Install Update**, and confirm Vitrine
    relaunches on the candidate version without an installer or authorization error.
16. **Real local HTML WebKit** — disconnect every network interface, copy
    `webkit/local-safe.html` with `pbcopy`, trigger Vitrine, and export a snapshot that
    visibly contains `VITRINE_LOCAL_SAFE`. The deterministic UI-test renderer is not
    acceptable evidence for this step.
17. **Remote subresource blocked** — reconnect, run
    `webkit/verify-remote-probe.sh evidence before`, copy
    `webkit/remote-resource-blocked.html`, trigger Vitrine, export the rendered
    `REMOTE_REQUEST_FAILED — VERIFY CONTROL` marker, and then run
    `webkit/verify-remote-probe.sh evidence after`. Both controls must succeed and their
    PNG bytes must be identical. `REMOTE_LOADED — FAIL` is a release blocker. The
    rendered `onerror` marker alone is not sufficient evidence.
18. **Real public URL WebKit** — copy `https://example.com`, accept the disclosure when
    shown, and export a real non-placeholder capture of the page.
19. **Literal-private subresources blocked** — run
    `webkit/private-subresource-probe.sh evidence prepare`, capture the public URL it puts
    on the clipboard through the real URL-capture path, export a snapshot containing
    `PRIVATE_SUBRESOURCE_PROBE_READY`, and run
    `webkit/private-subresource-probe.sh evidence verify`. Require its structured metadata
    to report zero private request bytes for the image, stylesheet, script, child frame,
    fetch, and WebSocket probes. Any observed loopback bytes are a release blocker.
20. **Loopback rejected immediately** — submit the `127.0.0.1` entry from
    `webkit/blocked-destinations.txt` and require the domain error before WebKit navigation
    begins; a later timeout is not a pass.
21. **Private destinations rejected immediately** — repeat with the private and
    link-local entries and require the same pre-navigation rejection.
22. **Uninstall** — quitting and trashing the app (or `brew uninstall --cask vitrine`)
    leaves no menu-bar icon and no login item behind.

These fixtures intentionally do **not** certify public-to-private redirect revalidation.
That policy remains protected by deterministic navigation-delegate tests. They also do not
certify public-hostname DNS rebinding or resolution-time private-address detection, because
WebKit content rules match the request URL rather than its resolved address. Never mark
either boundary as clean-Mac validated from this manual journey.

Complete the Tahoe entry in `webkit/qualification-log.json`, change
`overallStatus` only after every required scenario passes, and keep screenshots/exports in
the handoff's `evidence/` directory. For PRO, record only the dedicated QA license label or a
**redacted** order/license identifier and the outcome. **Never record** the raw license key,
embedded private signing key, token contents, private page data, or cookies. Before the first
public sale — and whenever checkout, pricing, fulfillment email, or product configuration
changes — also complete a production-mode checkout from the public website and confirm the
license email arrives. The optional
`codesign`/`spctl`/`plutil`/`stapler` checks above run automatically; the interactive items
above are the manual half. See [`ACTIVATION.md`](ACTIVATION.md) for exact secret-safe CLI and
token-permission commands.

The direct-download lifecycle can deactivate seats created by current builds because the
activation record retains the exact provider instance. Include that explicit Settings →
About action in buyer-journey QA when activation/deactivation code changes. Activations
created by older builds without that record still require the purchase portal or support.
Automatic cross-device Restore and periodic remote seat/refund re-validation remain out of
scope. Upgrades/offline relaunches preserve the local token; a clean Mac activates the
license again.

## Checklist

- [ ] `make test` green (includes the launch-gallery render regression + artifact checks)
- [ ] `make icon` up to date
- [ ] Version bumped with `make bump VERSION=x.y.z BUILD=n`, which rewrites the six
      mechanical sites together — `project.yml`, `CLIVersion.swift`, the cask,
      `Commercial.astro`, the README version badge and sentences, and `docs/APP-STORE.md`
      — and prints the prose it deliberately leaves to you. It refuses a version the tag
      guard would reject, refuses a build that does not move forward, and fails loudly if
      any anchor stops matching rather than skipping that file
- [ ] `CHANGELOG.md` updated: promote `[Unreleased]` to `## [x.y.z] - YYYY-MM-DD`, open a
      fresh `[Unreleased]`, refresh the compare links, then `make changelog-check`
- [ ] Release note added to `Vitrine/Help/ReleaseNotes.swift` (newest first; version
      matches `MARKETING_VERSION`), and `docs/HELP.md` updated if Help content changed
- [ ] The new headline and highlights added to `Vitrine/Resources/Localizable.xcstrings`
      with Spanish translations, keyed by their exact English text
- [ ] Website release highlights updated in `site/src/i18n/content.ts` (English and
      Spanish), with the pinned first highlight in `site/scripts/validate-build.mjs`; `cd
      site && npm test` confirms their version matches `MARKETING_VERSION`
- [ ] **Visual review against the launch gallery** done (re-run `make gallery` if a
      visual change landed; review the `Tests/Fixtures/Samples/` diff) — see DESIGN-QA.md
- [ ] `UI tests` CI job green on the release commit (or `make test-ui` run locally)
- [ ] Annotated tag pushed on the squash commit, **after the bump pull request merges**,
      never on the pre-bump commit:
      the release workflow compares the tag against `MARKETING_VERSION` and aborts when
      they disagree, leaving the DMG job skipped
- [ ] Tag pushed; `verify`, `candidate`, `candidate-qa`, `publish`, `published-qa`,
      `distribute`, and `deploy-site` green (the tap cask update is automated; open a tap PR
      only as the incident fallback above)
- [ ] Live channels verified: immutable GitHub release, Sparkle `appcast.xml`, Homebrew tap
      cask, and `vitrineframe.app` all report `x.y.z` (optional clean-Mac manual QA and
      N→N+1 Sparkle audit can be run on demand before or after release)

## Strict export-image comparisons

`make test-goldens` requires a successful pixel comparison for every export
scenario and the default social card. Both fixture manifests pin the OS version
and build, CPU architecture, Swift language mode, Xcode build and SDK build.
Missing fixtures, drifted environments, missing comparisons and smoke-only output
fail the strict lane; a green build with zero selected tests cannot qualify it.
The existing channel tolerance (2/255) and differing-pixel limit (0.1%) are unchanged.

CI's Tahoe build runs strict comparisons with the Xcode build recorded in the
golden manifest, selected for that step only; every other step uses the latest
stable Xcode. A missing Xcode build fails the lane and records review candidates on
the default Xcode. The runner OS image can still change: that is a qualification
failure requiring baseline review, not permission to skip pixels. When a review shows the
recorded renders are pixel-identical on another image (for example while GitHub rolls
an image out), the manifest may list it under `qualifiedImages`; strict comparisons
then run on either image. Ordinary unit tests run render smoke;
`make test-goldens GOLDEN_MODE=smoke` requests that contract explicitly. Smoke is not
visual regression certification. Result bundles and logs identify each comparison.

When intentional rendering or image changes require a new baseline, run
`make record-goldens` on the intended image, review all export and social-card PNGs,
and commit their manifests together. On a failed hosted strict run, CI records
candidates into a separate artifact directory: it never replaces committed fixtures
or reruns the failed gate against those candidates. Download and inspect those
artifacts before accepting a baseline, then rerun strict comparisons on the new SHA.
`GOLDEN_DEST_ROOT=/path/to/candidates make record-goldens` keeps local candidates
separate too. `make golden-check` tests omitted, duplicate and unqualified receipts.
