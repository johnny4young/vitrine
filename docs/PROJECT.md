# Vitrine — Project Overview

Vitrine is a source-available macOS menu-bar app for turning code, terminal output,
web content, social cards, and imported images into polished, reproducible assets.
It is native, fast, and local-first: the render core does not depend on a hosted
service, an account, analytics, or telemetry.

This document records the product that exists today. Release history belongs in
[`CHANGELOG.md`](../CHANGELOG.md); implementation details belong in
[`ARCHITECTURE.md`](ARCHITECTURE.md); maintainer planning is intentionally not part
of the published repository.

## Product position

Vitrine keeps the workflow close to the clipboard, menu bar, editor, command
line, and macOS automation surfaces. It does not need to claim that every
alternative is browser-only or online: [Ray.so](https://github.com/raycast/ray-so)
is an open-source web code-image tool, [Carbon](https://github.com/carbon-app/carbon)
documents offline PWA use, and the
[Codeshot App Store listing](https://apps.apple.com/us/app/codeshot/id1541665460)
describes a native Mac/iPhone app with Shortcuts and an MCP server. These
primary-source observations were checked in September 2026; capabilities and
prices can change. They establish workflow alternatives, not a feature ranking
or evidence that Vitrine is faster. Vitrine's intended strengths are:

- native macOS interaction and startup behavior;
- deterministic, reusable rendering across the app, CLI, Shortcuts, Services, and
  App Intents;
- code, terminal, web, social-card, and imported-image inputs in one pipeline;
- on-device privacy features such as secret detection, OCR, and redaction;
- reproducible visual fixtures and performance budgets;
- no mandatory account, subscription, or cloud renderer.

The product is intentionally not a general-purpose screen recorder, a cloud-first
design suite, or a cross-platform shell. See [`SCREEN-CAPTURE.md`](SCREEN-CAPTURE.md)
for the decision to avoid arbitrary display and window capture.

The [capability reference](CAPABILITIES.md) states the Free/PRO and
distribution-channel contract in one place. A new user can follow the
[synthetic first-capture tutorial](FIRST-CAPTURE.md) without buying PRO.

## Technology

- Swift 6.2, SwiftUI, and focused AppKit integration; why it stays Swift is recorded in
  [ADR 0002](decisions/0002-swift-stack-rust-on-demand.md)
- XcodeGen, with `project.yml` as the project source of truth
- Vendored Highlight.js (JavaScriptCore) behind `HighlightJSEngine` / `HighlightManager`
  for syntax highlighting, and `libghostty-vt` (MIT XCFramework) for VT terminal emulation
- WebKit for local HTML and user-requested webpage rendering
- Vision for on-device OCR
- ImageRenderer and ImageIO for color-managed raster export
- Swift Testing and XCTest UI automation

The deployment floor is macOS 15 Sequoia on Apple silicon, and runtime qualification
covers Tahoe explicitly; newer APIs may be adopted behind availability checks when
they add meaningful value without fragmenting the codebase.

## Distribution and business model

The source is licensed under FSL-1.1-MIT (converting to MIT two years after each
release) and the core product is free to use. Signed, notarized releases are
available through two canonical channels: the signed, notarized DMG linked by the
website and GitHub Releases, and the Homebrew cask. Homebrew is the recommended
developer route because it also places the CLI on `PATH`; the DMG is the direct route
and can enable its embedded CLI from Settings. The optional App Store build is a
secondary GUI-only channel rather than a prerequisite or a replacement for either
canonical route.

An optional PRO purchase (perpetual license + 1 year of included updates on direct download,
with optional renewal after 12 months; one-time StoreKit IAP on the optional App Store channel)
funds development. PRO adds Brand Kit,
multi-size export, carousel workflows, and advanced automation-oriented capabilities.
Basic `vgrab` terminal capture, the render core, and the normal editing workflow remain
available without PRO. StoreKit is used for the App Store channel; the direct-download
channel verifies signed license
data locally. See [`PRO.md`](PRO.md) and [`ACTIVATION.md`](ACTIVATION.md).

There is **no expiring trial**. The indefinitely usable free core is the product's
evaluation surface: no watermark, resolution cap, account, or launch-time nag. PRO is
never temporarily unlocked; its paywall appears only when a user explicitly invokes a
PRO action. This keeps the promise testable and avoids a second entitlement lifecycle
whose expiry, clock, offline, and recovery behavior could drift from the real license.

## Privacy and permissions

Vitrine renders user content on the Mac; normal editing content never leaves the
Mac. It has no analytics SDK and sends no telemetry. The App Store build does not
request the `com.apple.security.network.client` entitlement. The signed
direct-download build has that narrowly documented entitlement for Sparkle,
explicit webpage capture, and user-requested remote image import.

URL and HTML snapshots are rendered locally in WebKit, with no remote screenshot
service. Only
explicit `http` and `https` inputs are accepted for remote capture, local and
private destinations are rejected, redirects are revalidated, and website data is
non-persistent unless the user explicitly chooses a logged-in session.

The app does not request Screen Recording or Accessibility permission. User-selected
file access, clipboard behavior, channel-specific entitlements, and their App Store
impact are documented in [`PERMISSIONS.md`](PERMISSIONS.md).

The privacy manifest declares no tracking and no collected data; the App Store
privacy label is **Data Not Collected**. Its only required-reason API category is
UserDefaults, used for the app's own settings.

## Quality contract

Every release is expected to preserve:

- one render contract shared by all entry points;
- strict input validation and bounded decoding, downloads, and caches;
- deterministic golden-image coverage for supported rendering surfaces;
- accessibility labels, keyboard access, and complete English and Spanish strings;
- a generated project that builds from a clean checkout;
- signed release artifacts whose version, notes, cask, and update feed agree.

The exact release process is in [`RELEASING.md`](RELEASING.md). Publicly shipped
behavior is summarized in [`README.md`](../README.md) and versioned in
[`CHANGELOG.md`](../CHANGELOG.md).
