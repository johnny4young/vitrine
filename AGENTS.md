# AGENTS.md — conventions for Vitrine

Guidance for AI agents and contributors. Keep it short; only non-obvious rules live here.

## Project generation

- **`project.yml` (XcodeGen) is the source of truth.** `Vitrine.xcodeproj` is generated
  and git-ignored. After editing `project.yml`, run `make project` (or `xcodegen
  generate`). Never hand-edit the `.xcodeproj`.
- Add Swift packages and build settings in `project.yml`, not in Xcode's UI (the change
  would be lost on regeneration).
- `xcodebuild` requires full Xcode. If `xcode-select -p` points at CommandLineTools,
  prefix builds with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (the
  `Makefile` already does this).

## Code

- **Swift 6** (latest language mode), SwiftUI-first, AppKit where needed.
- **Concurrency:** the project sets `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` +
  `SWIFT_APPROACHABLE_CONCURRENCY = YES` (Swift 6.2). Everything is `@MainActor` by
  default — do **not** sprinkle `@MainActor` or `nonisolated(unsafe)`; mark
  `nonisolated` only where you genuinely leave the main actor, and prefer structured
  concurrency (`async` / `AsyncStream`) over completion-handler bridging.
- **No legacy/deprecated APIs.** Use modern equivalents (e.g. `ImageRenderer` + ImageIO
  for PNG, `KeyboardShortcuts.events(_:for:)` not `on(_:for:)`).
- **Formatting:** run `make format` before committing; `make lint` must pass
  (Apple `swift-format`, configured by [`.swift-format`](.swift-format)).
- Match the module layout under `Vitrine/` (see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)).
- `TODO` comments must describe the missing behavior directly. Do not put private
  planning identifiers, private work-item names, or local-document references in tracked files.
- No network code in the core. Sandboxed without `network.client`; user content never
  leaves the Mac.
- **Licenses:** never copy code from GPL or AGPL projects; read them for ideas only.
  Check the license before bringing in any third-party code, dependency or asset. If a
  Rust UI ever uses GPUI (Apache-2.0), never depend on or copy Zed's GPL-3.0 crates `ui`,
  `theme`, `editor`, `component`, `terminal` or `terminal_view`.

## CI

- PR CI runs `Static checks (Linux)` (including parallel `make -j4 lint-scripts` and conditional `site/` checks) plus tiered `Build & test · Tahoe 26` (single Debug coverage build on Swift, `scripts/*-version.env` or `scripts/fetch-*.sh` PRs, `make test-repository` via `VitrineRepository` on repository-contract/other script PRs, `make build-ui-tests` on `UITests`-only PRs, skipped on docs/site/tooling PRs); `Build & test · Sequoia 15` (`VitrineHostedProbe`) runs on PRs touching macOS 15 availability/fallback surfaces or `project.yml`/`Makefile`/`ci.yml`. `push: main` skips macOS, and there are no scheduled macOS crons. Release build, performance budget, strict goldens, UI tests (`make test-ui`), visual tour (`make test-visual`), sanitizers (`make test-asan`, `make test-tsan`), and controlled WebKit checks (`make test-web-capture`) run locally or via manual `workflow_dispatch`.
- **Probes share five macOS runners with every repository on the account.** A temporary
  or diagnostic workflow, or a dispatch used as one, always sets `timeout-minutes`; one
  that fans out (a matrix, repeated runs) also sets `strategy.max-parallel: 2`. Run it
  between 07:00 and 11:00 UTC when it can wait. Release and full-suite runs are
  not probes.

## Prose & language

- **All committed prose is in clean English** — README, docs, code comments, commit
  messages, UI strings. No Spanglish (do not mix languages in committed text). This
  applies only to committed content, not to chat.

## Website

- The public website lives in **`site/`** as a standalone Astro package. Keep it
  statically rendered and framework-free in the browser: Astro components, semantic
  HTML, vanilla CSS, and small vanilla JavaScript modules only — no React runtime.
- Website assets belong in `site/public/`, not `docs/`. Run `cd site && npm test` after
  any website, metadata, translation, asset, or deployment change.

## Commits

- **Never add AI co-authorship or "generated-by" trailers** to commits or PRs
  (no `Co-Authored-By: Claude…`, no `🤖 Generated with…`). Only on explicit request.
- Conventional, imperative subject lines (e.g. `feat(menubar): add Theme submenu`).
- Keep private planning identifiers out of commit subjects, PR text, code, and docs.

## Verifying a change

- `make check-pr-fast` for the fast local diff-scoped pre-PR gate (`make -j4 lint-scripts` + `make lint-swift` + minimal Xcode scheme for your diff).
- `make check-pr` for the full local unit gate (`make lint` + `make test`), and `make check-pr-full` to include `make build-release`.
- `make build` for a headless Debug build; `make test-ui` / `make test-visual` locally when UI or visual-tour behavior changes; `make qa-sequoia-vm` to smoke-test the host-built app/CLI inside an isolated VMPal Sequoia clone (0 GB persisted).
- Local `make` reuses `SHARED_DERIVED_DATA` (`~/Library/Developer/Xcode/DerivedData/Vitrine-shared`) across git worktrees and prefers `~/.local/bin/xcodegen` when present; run `./scripts/install-git-hooks.sh` to opt in to a `pre-push` `make lint-swift` hook.
- For UI behavior, run from Xcode (▶︎) and confirm the menu-bar icon appears with no
  Dock icon (`LSUIElement`).
