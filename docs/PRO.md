# Vitrine PRO — Monetization Architecture

A guide to the open-core PRO subsystem for anyone working on it. The governing principle:
**the entitlement gate lives at the edges (UI actions, CLI, Shortcuts, Services) and never
touches the render core (`ExportManager`, `SnapshotCanvas`) or the golden suite.** Every
shipped feature produces the same pixels with or without a license; PRO only adds *new*
output and unlocks *new* surfaces.

## Map

| Concern | Files |
| --- | --- |
| Entitlement state | `Vitrine/Pro/Entitlements.swift` — `Entitlements` (`@MainActor @Observable`, `isPro`), `ProFeature`, `EntitlementProvider`, `FreeProvider`, `#if DEBUG DebugUnlockProvider`; `Vitrine/App/AppEnvironment.swift` owns the app-wide instance |
| App Store provider | `Vitrine/Pro/StoreKitProvider.swift` — non-consumable IAP `com.johnny4young.vitrine.pro` |
| Signed license token | `VitrineDomain/Licensing/LicenseToken.swift` — Ed25519 `LicenseToken`/`LicenseVerifier`/`LicenseSigner`, shared by the app and CLI |
| Direct-download provider | `Vitrine/Pro/LicenseKey.swift` — Keychain-stored `LicenseActivationRecord`, `#if VITRINE_DIRECT_DOWNLOAD LicenseKeyProvider` |
| CLI entitlement (out-of-process) | `Vitrine/CLI/CLIEntitlement.swift` — offline token verify + Debug bypass |
| Gating UI | `Vitrine/Pro/ProGate.swift` — `View.proGated(_:entitlements:action:)`, `ProBadge`, `PaywallSheet` |
| Feature: Brand Kit | `Vitrine/Pro/BrandKit.swift` (`BrandKit`, `@MainActor BrandKitStore`), `VitrineRendering/Models/SnapshotConfig.swift` (`Watermark`), `VitrineRendering/Canvas/WatermarkBadge.swift` |
| Feature: multi-size export | `Vitrine/Export/ExportManager+Batch.swift` (`exportPresetSizes`), `Vitrine/Export/MultiSizeExportView.swift` |
| Feature: carousel export | `Vitrine/Export/ExportManager+Batch.swift` (`exportCarousel`), `Vitrine/Export/CarouselExportView.swift`, `Vitrine/Export/CarouselFilmstrip.swift`, `Vitrine/Export/CarouselPaginator.swift` |
| Feature: automation gating | `VitrineCLI/CLICommandLine.swift`, `Vitrine/CLI/CLIOptions.swift` (`Command.requiresPro`), `Vitrine/AppIntents/RenderCodeImageIntent.swift`, `Vitrine/Services/CodeImageService.swift`, `Vitrine/CLI/CLIRenderer.swift` (`runBatch`) |
| Tests | `Tests/EntitlementsTests.swift`, `Tests/LicenseActivationTests.swift`, `RepositoryTests/ProDocumentationTests.swift`, `Tests/BrandKitTests.swift`, `Tests/MultiSizeExportTests.swift`, `Tests/CLI/CLIEntitlementTests.swift`, `UITests/VitrineUITests.swift` |

## Product contract: evaluation and distribution

There is **no expiring trial** and no temporary PRO entitlement. The indefinitely usable
free core is the evaluation surface: normal capture and editing, export without a
watermark or resolution cap, and basic `vgrab` terminal capture. A PRO sheet appears
only after the user invokes a gated action; Vitrine never starts with a sales prompt.
This deliberately avoids trial-expiry clocks, offline grace periods, and recovery state
that would create a second licensing lifecycle beside the signed-token model below.

The canonical distribution channels are Homebrew and the signed, notarized DMG. Both use
the direct-download entitlement provider and ship the CLI; Homebrew also puts it on
`PATH`. The optional App Store build is a secondary GUI-only channel: it uses StoreKit,
omits the CLI, and is not a requirement for evaluating or buying Vitrine.

## Entitlement resolution

`AppEnvironment` owns the app-wide `Entitlements` instance and injects that same reference into
settings, editor, menu-bar, Services, and other in-process surfaces. `Entitlements.shared` is a
thin forwarder to that composition root for framework adapters that the system instantiates.
`isPro` is seeded synchronously from the active provider's `cachedIsPro` at boot (no flicker, no
network) and updated by `refresh()`. `Entitlements.makeDefault(environment:)` selects a complete
Debug UI fixture when explicitly requested; every normal launch chooses its provider in
`defaultProvider(environment:)`:

```
#if DEBUG && managed UI markers     → isolated managed fixture (UI automation only)
#if DEBUG && VITRINE_PRO_UNLOCK==1  → DebugUnlockProvider    (local QA only; see "Local unlock")
#if VITRINE_DIRECT_DOWNLOAD         → LicenseKeyProvider      (DMG: offline Ed25519 token)
#else                               → StoreKitProvider        (App Store: non-consumable IAP)
```

`ProFeature` (`brandKit`, `multiSizeExport`, `carouselExport`, `automation`, `advancedFrames`) carries its own paywall copy.
`isUnlocked(_:)` follows `isPro` as a single v1 tier — the per-feature signature keeps call
sites honest and leaves room for finer gating later.

## The direct-download license model (offline, honor-based)

The official direct-download build validates a Polar license key once, confirms that the
response belongs to the build-pinned Polar organization and Vitrine PRO benefit (and is active
and unexpired), then signs the
offline `LicenseToken` **locally** with the build-injected Ed25519 private key
(`LicenseSigningKey.embedded`). This is a deliberate honor/convenience model, not server-side
DRM: the private key is injected into the signed release binary and can be extracted from it.
It is not committed to source, but distribution means it is not a trusted-server secret.
A signature does not exclusively attest a purchase; tokens are not hardware-bound and do not
implement refund revocation. An unmodified from-source build without injection cannot mint a
token. No backend, obfuscation, or client-key migration is part of this model.

The app embeds the matching public key in `LicenseVerifier.embedded` and verifies the stored
token **offline** at every launch (`LicenseKeyProvider.cachedIsPro = storedValidToken != nil`).
Tamper / wrong-key / malformed tokens all fail closed. The CLI is a separate process, so it
re-verifies the same token itself via `CLIEntitlement` (no StoreKit↔CLI bridge, no App Group) —
this is why `LicenseVerifier` is compiled unconditionally while `LicenseKeyProvider` is
`#if VITRINE_DIRECT_DOWNLOAD`.

New activations send the generic seat name **Vitrine**, not the computer name. Existing seats
keep their names and instance ids; there is no renaming or reactivation migration.
Only one activation request can run at a time, and a recoverable record blocks a new seat.
A seat that an activation created but Vitrine cannot use or record is released once, best effort.
See [ACTIVATION.md](ACTIVATION.md#concurrency-and-partial-persistence) for partial-write recovery.

New activations also store the validated raw key, license id, and Polar activation id in a
separate local Keychain `LicenseActivationRecord`. That record never enters defaults, the
CLI token mirror, diagnostics, logs, or screenshots. Settings uses it only after an explicit
confirmation to release the exact provider seat. Remote refusal or network failure preserves
PRO; only a conclusive provider result permits matching-record cleanup, and successful cleanup
re-locks the app and CLI together.

### Perpetual license and update term

The direct-download PRO license is perpetual and includes one year of updates, with an optional
renewal after 12 months (Polar checkout terms; not a subscription). The app does not currently
enforce or track the update term: the signed token carries only the license id and the activation
time, and Sparkle serves every build to every Mac. The license key must never expire, because
activation rejects an expired key.

## The export seam — how Brand Kit reaches output without touching the core

`Watermark` is a small, self-contained value (text + resolved logo bytes + tint + placement) so
`SnapshotConfig` stays `Equatable` and `SnapshotCanvas` draws it deterministically with no store
dependency. `SnapshotConfig.watermark` defaults `nil`; `WatermarkOverlay` (in `WatermarkBadge.swift`)
returns its content **unchanged** when nil — so the default render and every golden are
byte-for-byte identical.

The watermark is *derived presentation*, never part of the saved style. It is injected only at
the single seam `AppSettings.exportConfig`:

```swift
var exportConfig: SnapshotConfig {
    var resolved = config
    resolved.watermark = brandKit.resolvedWatermark(isPro: entitlements.isPro)
    return resolved
}
```

`BrandKitStore.resolvedWatermark(isPro:)` is the only gate that turns a kit into a mark — it
returns `nil` unless `isEnabled && isPro && hasContent`. **Every image export surface renders
`exportConfig`, not the stored `config`** (editor save/copy/share/data-URI, QuickCapture's export
path, Shortcuts, Services). The stored `config` is never watermarked, so persistence, the
"diverged from preset" bookkeeping, per-window sessions, and the golden suite are all
unaffected.

## Gating UI

`ProGate.swift` provides `someLabel.proGated(.feature, entitlements: entitlements) { action }` — runs `action` when unlocked,
otherwise presents `PaywallSheet` and shows a discreet `ProBadge`. It is **non-nagging**: the
paywall appears only on a tap of a gated action, never on launch. Settings panes that hold many
controls (the Brand Kit pane) use an explicit locked→upsell / unlocked→controls split instead
of the modifier. `PaywallSheet` reads its copy from the `ProFeature` and shows the per-build
unlock path (StoreKit buy + Restore, or a license-key field). Locked controls expose a
localized `Requires PRO` accessibility value. Compact toolbar menus include the same
requirement in their native menu-item title, which AppKit exposes instead of a button
value. Decorative badges are hidden from the control's accessibility label to avoid
duplicate speech. The requested feature's benefit
and the Escape/Not now exit remain available in the sheet.

The Store paywall loads `Product.displayPrice` through the injected `StoreKitClient` and
shows that storefront-localized string unchanged. A failed or missing offer shows Retry;
Buy stays disabled until a price is available, while Restore and Not now remain usable.
Cancelled or replaced price tasks cannot update a dismissed/newer sheet. Direct-download
builds do not show a guessed checkout price.

For account-free Store UI qualification, Debug Store builds have an explicit isolated
`VITRINE_MANAGED_STORE_UI_TEST` fixture (`price-available`, `price-retry`, or
`price-unavailable`) which also requires `VITRINE_USER_DEFAULTS_SUITE`. Its synthetic
price and local restore do not contact StoreKit or make a purchase; the fixture is absent
from Release. Both Debug channels compile and exercise the fixture's provider graph in
unit tests; only the Store app entry point can select it from the environment. This keeps
its isolation and price behavior covered in the default CI lane too. Run Store tests with
`VITRINE_CHANNEL_CONDITIONS=` rather than replacing
`SWIFT_ACTIVE_COMPILATION_CONDITIONS`, which would erase target-specific hostless test
flags. The default channel remains direct download. Real storefront and assistive-technology
qualification still require their own evidence; injected tests do not certify either.

## Automation gating

In-process surfaces gate on their injected `environment.entitlements.isUnlocked(.automation)`:
`RenderCodeImageIntent.perform()` (→ `IntentRenderError`), `CodeImageService.process()`
(→ `.failed`, injectable for tests). `OpenCodeInEditorIntent` is a free handoff
and does not render an image. The CLI is out-of-process and applies capability
policy before file I/O. `terminal-capture` is the constrained free operation emitted by `vgrab`: it
forces terminal language, requires clipboard copy or editor handoff, and accepts only terminal
width plus filename/title context. The parser rejects every general style, output, sidecar, and
automation flag on that command. `render --edit` is also free: it only hands text to the
editor, matching the free Open Code in Editor intent. It cannot copy, save an image, emit
sidecars, or accept render-only style options. Closing the editor does not create an export.
`render` image output, `multi-size`, `batch`, and `steps` remain PRO. `CLICommandLine` authorizes the
validated operation before AppKit initialization or input reads; free handoffs never inspect
the activation token. `CLIRenderer` stays independently testable. Both `vgrab` and `vpane`
use the free `terminal-capture` / `vitrine run` paths with and without `-e`.
`vitrine batch <dir> --out <dir>` fans the per-file render over a folder;
`--recursive` opts into nested folders while preserving their relative output paths, and
`--fail-on-skipped` turns any skipped file into a non-zero automation exit after the
readable files are rendered. `--skipped-report <json>` can be paired with either mode
to save a local skipped-files artifact for CI upload.

## Build flags & local unlock

`VITRINE_DIRECT_DOWNLOAD` (project base) ships in the DMG and is stripped from the App Store
build. `DEBUG` is defined **only** in the Debug configuration (`project.yml` per-config settings:
app Debug = `VITRINE_DIRECT_DOWNLOAD DEBUG`, CLI Debug = `DEBUG`, Release = no `DEBUG`). A
config-level `SWIFT_ACTIVE_COMPILATION_CONDITIONS` *replaces* the base (even with `$(inherited)`),
so the Debug values are spelled out in full.

**Local unlock for QA:** launch with `VITRINE_PRO_UNLOCK=1` (app and CLI). It selects
`DebugUnlockProvider` / the CLI bypass, both wrapped in `#if DEBUG` and therefore physically
absent from any Release binary. `EntitlementsTests.debugUnlockProviderIsCompiledOutOfRelease`
and `CLIAutomationTests.theEnvBypassIsCompiledOutOfRelease` source-scan guardrail that the unlock
can never ship.

**Managed-license UI automation:** the direct-download Debug app can construct a complete active
license graph only when both `VITRINE_MANAGED_LICENSE_UI_TEST=1` and a non-empty
`VITRINE_USER_DEFAULTS_SUITE` are present. `ManagedLicenseUITestFixture` uses an ephemeral Ed25519
key, in-memory stores, a nonexistent temporary CLI path, and a local deactivator. It never reads a
real Keychain item, carries a production credential, mutates the user's CLI entitlement, or
contacts the network. The entire file is guarded by `#if DEBUG && VITRINE_DIRECT_DOWNLOAD`, and
`EntitlementsTests` source-scan those isolation and compile-guard contracts. Release validation
must additionally build the optimized product and inspect it for the fixture's environment and
key marker strings.

## Release/account status and certification

The direct-download production path is wired: the app and website read the Polar Vitrine PRO
checkout URL, the release workflow injects `VITRINE_LICENSE_SIGNING_KEY` plus the Polar
organization/benefit identifiers, the runtime pins the public key, and `scripts/qa-release.sh`
rejects a published artifact whose private signer is missing or malformed. None of those static
facts proves that a real buyer journey succeeded.

Every direct-download release still needs the secret-safe published-artifact procedure in
[`ACTIVATION.md`](ACTIVATION.md) and [`RELEASING.md`](RELEASING.md): online activation with a
dedicated live QA license, offline relaunch, a PRO-only GUI action, the PRO-only CLI `multi-size`
path, and a non-empty mode-`0600` token mirror. Record pass/fail evidence, but never the raw
license key, private signing key, or token contents.

The App Store channel remains separate: its StoreKit non-consumable and real purchase/restore
journey must be certified before that channel is distributed.

**Known direct-download lifecycle boundary:** Settings → About can deactivate seats created by
current builds because activation retains the exact Polar activation identity. Tokens
minted before activation records existed remain valid offline, but the app cannot reconstruct
their provider instance; those users must release the seat through the purchase portal or
support. Moving to a clean Mac still requires activating again. A Migration Assistant transfer is
untested: the Keychain items are [not bound to one Mac](ACTIVATION.md#security-notes), so they may
move with the user. Automatic cross-device Restore, periodic refund revocation, and
background provider validation are not implemented and must not be claimed as supported.

## Invariants to preserve

1. Never resolve a watermark, read entitlements, or gate inside `ExportManager`/`SnapshotCanvas`
   or any golden-test path — only at edges and the `exportConfig` seam.
2. New PRO visuals are additive + default-off on `SnapshotConfig` (like `annotations`/`metadata`)
   so goldens stay byte-identical.
3. Any local unlock stays `#if DEBUG` with a source-scan guardrail test.
4. Advanced CLI commands verify tokens themselves; they must never depend on the app's
   `Entitlements` graph (which resolves via StoreKit in an App Store process). The free
   `terminal-capture` command must stay constrained by an explicit parser allowlist.
5. A successful provider response is not enough: direct-download activation must match the
   pinned Polar organization and benefit ids and reject foreign, expired, incomplete, or inactive keys.
6. Invalid static public-key or HTTPS-link configuration must fail closed, never terminate app or
   CLI startup: an unconfigured verifier rejects every token, provider calls stop before sending
   credentials, and unavailable external links stay out of the UI.
