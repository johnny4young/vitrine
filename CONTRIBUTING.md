# Contributing to Vitrine

Thanks for your interest! Vitrine is licensed under **FSL-1.1-MIT** (Functional
Source License, Version 1.1, converting to MIT two years after each release; see
[LICENSE](LICENSE)) and contributions are welcome — **themes and language tweaks
especially.** By submitting a contribution, you grant the project maintainer a
perpetual, irrevocable, worldwide, non-exclusive, royalty-free, sublicensable
copyright and patent license to use, modify, redistribute, and relicense your
contribution as part of Vitrine (including under FSL-1.1-MIT, MIT upon
conversion, and commercial offerings). Security issues go through
[SECURITY.md](SECURITY.md) (privately), never a public issue.
Participation is governed by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and usage
questions are routed through [SUPPORT.md](SUPPORT.md).

## Prerequisites

- macOS 15+ on Apple silicon and **Xcode 26+**
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), installed from the verified
  release asset with `./scripts/install-xcodegen.sh`
- Node.js matching `engines.node` in [`site/package.json`](site/package.json) for
  changes under `site/`
- Python 3.10+ for build-boundary metrics and their tooling check

## Setup

```bash
git clone https://github.com/johnny4young/vitrine.git
cd vitrine
./scripts/install-xcodegen.sh
export PATH="$HOME/.local/bin:$PATH"
make            # generates Vitrine.xcodeproj and opens it in Xcode
```

`Vitrine.xcodeproj` is **generated from [`project.yml`](project.yml)** and is not
committed — this avoids project-file merge conflicts and keeps the spec authoritative.
Always run `make project` after pulling changes that touch `project.yml`.

## Make targets

| Target          | Does                                                          |
| --------------- | ------------------------------------------------------------ |
| `make` / `make all` | bootstrap + generate the project + open in Xcode         |
| `make project`  | `xcodegen generate` → `Vitrine.xcodeproj`                    |
| `make open`     | open the generated project in Xcode                          |
| `make build`    | headless `xcodebuild` compile-check (Debug)                  |
| `make build-release` | optimized Apple-silicon compile-check (arm64)          |
| `make test`     | run the Swift Testing unit suite (~25 s)                     |
| `make test-repository` | run only the repository-contract suites (docs, workflows) |
| `make build-ui-tests` | compile the UI tests (no automation permission needed) |
| `make test-ui`  | run the XCUITest smokes (first run asks for UI automation)   |
| `make test-visual` | run the strict UI screenshot tour and export 53 reviewed PNGs |
| `make cli`      | build the `vitrine` command-line renderer                    |
| `make build-boundaries` | sample clean/incremental builds and focused test build/startup |
| `make gallery`  | regenerate the launch-gallery design-QA samples              |
| `make record-goldens` | regenerate the golden-image baseline (deliberate visual changes only) |
| `make site-test` | type-check, build, and validate the Astro website             |
| `make format`   | format Swift sources in place (Apple `swift-format`)         |
| `make lint`     | lint Swift sources and script self-tests (`lint-scripts` + `lint-swift`) |
| `make check-pr-fast` | fast diff-scoped local pre-PR gate (`lint-scripts`, `lint-swift`, minimal test target) |
| `make check-pr` | full local pre-PR gate (`lint` + `test`)                     |
| `make check-pr-full` | full pre-release local gate (`lint` + `build-release` + `test`) |
| `make qa-sequoia-vm` | smoke-test the host-built app/CLI in an isolated VMPal Sequoia clone |
| `make clean`    | remove the generated project and workspace build artifacts   |
| `make clean-derived` | remove the shared local `Vitrine-shared` DerivedData cache |

The opt-in tour in
[`UITests/ScreenshotTourUITests.swift`](UITests/ScreenshotTourUITests.swift)
is a separate visual gate. Run `make test-visual`; it keeps canonical attachments in
`build/screenshot-tour.xcresult`, validates the required state manifest, and exports
review-friendly PNGs to `build/screenshot-tour/`.

> `make` auto-detects full Xcode via `DEVELOPER_DIR` even when `xcode-select` points at
> the Command Line Tools.

## Behavioral regression tests

- `TerminalCorpusTests` uses four fixed seeds and four widths, with 128 complete VT
  commands per case. Grid bounds, wide-cell pairs and fresh-prefix replay must agree
  after every command. Failed arguments and step numbers reproduce without a random
  seed service. Reviewed scroll/wide-glyph examples provide explicit expected output;
  replay alone is not an independent terminal specification. This is not a streaming
  byte-chunk parser test or an unbounded fuzzer.
- The corpus belongs to `make test-asan`'s required execution inventory. A successful
  build or an omitted suite does not qualify it. Sanitizers retain their existing
  weekly/manual, non-required policy.
- Annotation geometry tests exercise the same canvas-space calculations used by
  the overlay. The native drawing/selection/resize/keyboard journey also runs at
  natural size and a scaled fixed destination; pure coordinate arithmetic alone
  does not prove SwiftUI gesture routing. History and nudge suites remain separate.
- Await operation handles to test debounce/format completion, including canceled
  operations. For native state without an awaitable completion, poll the actual
  condition with a bounded deadline instead of sleeping and assuming it finished.
- Remove structural guards only when equivalent behavioral coverage exists. The
  terminal file-placement guard is replaced; module boundaries, WebKit ownership and
  editor invalidation guards remain until their distinct contracts have replacements.

## CI test lanes

Locally, run `make check-pr-fast` for the fast diff-scoped gate (script lint, Swift lint,
and the minimal Xcode scheme for your change) or `make check-pr` for the full local lint +
unit test gate. `make test` and `make test-coverage` remain complete local suite runs.

Pull-request CI runs `Static checks (Linux)` (parallel `make -j4 lint-scripts` and
conditional `site/` validation) plus tiered `Build & test · Tahoe 26` (Debug coverage build
on Swift PRs, `make test-repository` via `VitrineRepository` on repository-contract/script
PRs, `make build-ui-tests` on `UITests`-only PRs, skipped on docs/site/tooling PRs), and
conditional `Build & test · Sequoia 15` (`VitrineHostedProbe`) when macOS 15 availability
surfaces or build/CI files change. Release builds, performance budgets (`make perf`),
strict goldens (`make test-goldens`), UI tests (`make test-ui`), visual tour
(`make test-visual`), and sanitizers (`make test-asan`, `make test-tsan`) run locally or
via manual `workflow_dispatch`.

On full certification dispatches, CI uses `make test-ci-coverage` to omit only the suites
executed separately through `make perf` and `make test-goldens`. `scripts/check-test-lanes.py`
owns both selections and verifies actual result-bundle inventories: all five coverage
bundles need passing tests, dedicated suites cannot overlap coverage, and every dedicated
suite must pass. Existing opt-in generator skips remain explicit in coverage; dedicated
lanes cannot qualify with skipped or empty suites. Both opt-in fixture recorders live
outside the comparison suites; `make record-goldens` still selects both explicitly.
Receipts are saved beside the `.xcresult`.

Timing runs explicitly disable coverage instrumentation. Golden runs retain the
qualified strict comparison on Tahoe. CoreText/AppKit suites stay serial.

## Conventions

See [AGENTS.md](AGENTS.md). In short:

- Edit `project.yml`, never the generated `.xcodeproj`.
- Swift 6, SwiftUI-first, `@MainActor`-by-default concurrency; keep the
  [`Vitrine/`](Vitrine) module layout. No deprecated APIs.
- Run `make format` before committing; `make lint` must pass.
- All committed prose (including UI strings and comments) is in **clean English**.
- New user-facing strings go in the String Catalog **with an `es` translation**
  (`LocalizationTests` enforces it).
- App-chrome styling reads the token layer in
  [`Vitrine/DesignSystem/`](Vitrine/DesignSystem) — never hard-code a hex in a view.
- The public website lives in [`site/`](site/) and uses Astro with semantic HTML,
  vanilla CSS, and vanilla JavaScript — no React runtime.
- Conventional, imperative commit subjects without private planning identifiers.
- **No AI co-authorship / "generated-by" trailers** in commits or PRs.

## Branch and pull request workflow

Start each change from an up-to-date `main` and keep the branch focused:

```bash
git switch main
git pull --ff-only
git switch -c <type>/<short-description>
```

Open a pull request early enough for CI and review to shape the change. The repository
uses squash merges so `main` stays linear, requires all repository-owned CI jobs, and
requires review conversations to be resolved before merge. Pull request titles become
the final commit subjects, so keep them conventional, imperative, and free of private
planning identifiers.

GitHub automatically deletes the remote head branch after merge. Clean the local copy
only after GitHub shows the pull request as merged:

```bash
git switch main
git pull --ff-only
git fetch --prune
git branch -D <type>/<short-description>
```

Squash merging creates a new commit on `main`, so Git cannot prove the original local
branch tip is an ancestor; that is why the last command uses `-D`. Verify the pull
request's merged state before running it. Never reuse a merged branch for unrelated
work.

## Adding a theme

Themes live in `VitrineDomain/Models/Theme.swift` (metadata and Highlight.js theme name).
Add the `Theme` value, include it in
`Theme.builtIns` (kept alphabetical by display name), and make sure the `hlJsTheme`
matches a bundled Highlight.js theme name.

## Adding a language

Languages live in `VitrineDomain/Models/Language.swift` (display name, file extensions,
and Highlight.js grammar id) alongside detection heuristics in
`VitrineDomain/Text/LanguageDetector.swift`. Confirm the grammar is bundled in
`VitrineRendering/Resources/HighlightJS/highlight.min.js` and add detection/rendering tests
before opening a PR.

## Website development

The marketing site in [`site/`](site/) is a standalone static Astro package (no React
runtime). Use the active Node.js LTS version in `site/.nvmrc` / `site/package.json`
`engines.node`:

```bash
cd site
npm ci
npm run dev   # local preview
npm test      # images + astro check + build + validation + unit tests
```

## Finding work

Open GitHub issues are the public source for contribution-sized work. Source `TODO`
comments must explain the missing behavior directly and must not reference private
planning documents or identifiers.
