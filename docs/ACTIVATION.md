# PRO activation — direct-download (Polar) runbook

How to operate and certify real PRO activation for the **direct-download / Homebrew (DMG)**
build. The checkout URL, release-secret injection, pinned product identity, online activation,
and offline token path are implemented. They are not self-certifying: every release still needs
the published-artifact journey below. The Mac App Store channel is separate — see
[APP-STORE.md](APP-STORE.md).

## How it works (the official app signs locally)

```
user pastes license key
   → LicenseActivationService validates it once online (Polar /v1/customer-portal/license-keys/activate)
     and requires the pinned Vitrine organization/benefit identity plus an active, unexpired license
   → on success the app mints a LicenseToken and signs it LOCALLY with the build-injected
     private key (LicenseSigningKey.embedded)
   → LicenseKeyProvider stores the signed token plus a separate device-only Keychain record
     containing the provider instance id and credential, mirrors the signed token to the CLI
     file (`pro-license.token`), and writes a non-secret seat reference (`pro-seat.json`,
     `licenseID` + `instanceID` only — never the raw license key) so a Mac restored via
     Migration Assistant can recover and release the previous Mac's seat
   → every later check (relaunch + the `vitrine` CLI) verifies that token OFFLINE against the
     embedded PUBLIC key — no network, no Polar round-trip
   → Settings > About can later release exactly that machine instance online; local PRO state
     is cleared only after a conclusive provider verdict and only if the record still matches
```

This is an **honor/convenience model**, not proof of purchase enforced by a trusted server.
The signing key ships in the distributed app and can be extracted. A signature detects casual
payload edits and lets the unmodified app and CLI agree offline; it cannot distinguish the
app from another signer using that same extracted key. Tokens are not bound to hardware and
have no automatic refund revocation. Keychain storage and file permissions are local access
controls, not copy prevention or DRM. We intentionally retain this model without a signing
backend, obfuscation, or a client-key migration.

An unmodified build compiled **from source** without the injected key cannot mint a token and
stays free. This is the default build configuration, not a restriction on modifying open source.

## Prerequisites

- The live Vitrine PRO Polar product with a License Keys benefit enabled and a dedicated live QA
  license whose activation seat can be reset between release checks.
- This repo, able to build the DMG (`scripts/build-dmg.sh`).
- A clean compatible Mac for the published-DMG certification. Do not certify from DerivedData.

## Step 1 — Generate a signing keypair (first setup or deliberate rotation only)

```sh
swift scripts/generate-license-keypair.swift
```

It prints a **PUBLIC** and a **PRIVATE** base64 value. They are a pair: a token signed with
PRIVATE verifies only against PUBLIC. Keep the PRIVATE value secret (your Keychain or a password
manager). **Never commit it.**

## Step 2 — Pin the public key and product identity (source — not secret)

In [`VitrineDomain/Licensing/LicenseToken.swift`](../VitrineDomain/Licensing/LicenseToken.swift), confirm
`LicensePublicKeys.productionBase64` matches the generated public key. If rotating, replace that
literal and update `embeddedPublicKeyIsThePinnedProductionKey` in
`Tests/EntitlementsTests.swift` in the same change. Keep
`embeddedVerifierRejectsForeignTokens` proving a foreign signer cannot unlock PRO.

In [`Vitrine/Pro/LicenseActivation.swift`](../Vitrine/Pro/LicenseActivation.swift), `PolarValidator`
reads `VitrinePolarOrganizationID` and `VitrinePolarBenefitID` from `Info.plist` (injected from
`VITRINE_POLAR_ORGANIZATION_ID` and `VITRINE_POLAR_BENEFIT_ID` at build time). These public UUIDs
prevent a valid license for another Polar product in the same organization from minting a Vitrine
token. A price change within the same product does not require an app update; replacing the
benefit does.

## Step 3 — Inject the PRIVATE key at build time (release machine only)

The private key rides into the official binary via the same env-var pattern as the entitlements
(`Makefile` → `project.yml` → Info.plist `VitrineLicenseSigningKey` → `LicenseSigningKey.embedded`).
On the **release machine only**, before building the DMG:

```sh
export VITRINE_LICENSE_SIGNING_KEY="<YOUR PRIVATE BASE64>"
export VITRINE_POLAR_ORGANIZATION_ID="<YOUR POLAR ORG UUID>"
export VITRINE_POLAR_BENEFIT_ID="<YOUR VITRINE PRO BENEFIT UUID>"
export VITRINE_POLAR_CHECKOUT_URL="<YOUR POLAR CHECKOUT LINK>"
scripts/build-dmg.sh
```

Any build without that variable set (CI, a contributor's checkout, `make build`) leaves it empty,
so `LicenseSigningKey.embedded == nil` and the build stays free. The value is never written to the
repo. Tip: keep it in your login Keychain and export it in the build step, e.g.
`export VITRINE_LICENSE_SIGNING_KEY="$(security find-generic-password -s vitrine-license-key -w)"`.

`release.yml` reads the three public Polar values from repository **variables** with the same
names, plus `PUBLIC_POLAR_CHECKOUT_PRO`, the checkout link the website's Buy button uses. Its
preflight fails when any is missing or either link is not `https://`.

## Step 4 — Polar product contract

1. Keep **Vitrine PRO** a one-time product. The website currently advertises **$19.99** during
   the 2026 launch period and a planned **$25** regular price; the public checkout must agree
   before either claim changes.
2. Attach a **License Keys** benefit to the product. Set the **activation limit** (e.g. 3 machines
   per license). New activations send the generic `label` **Vitrine**, never the Mac's hostname or
   user-defined computer name. Existing provider activations are not renamed or reactivated; their
   stored activation ids remain the basis for release. Generic seat names may look identical in the
   customer portal.
3. No API key is embedded in the app: activation uses only the buyer's license key and public
   `organization_id` against the public `/v1/customer-portal/license-keys/activate` endpoint, which
   `PolarValidator` already calls.
4. Production activation accepts only the pinned Polar `organization_id` and `benefit_id`, a
   `granted` status, an unexpired key, and a traceable license id. Any missing or foreign identity
   fails closed.

## Step 5 — Certify the published direct-download artifact

- **Local, before real keys (anyone):** run a DEBUG build with `VITRINE_PRO_UNLOCK=1` — unlocks
  the app (`DebugUnlockProvider`) and the CLI (`CLIEntitlement`) for manual QA. This path is
  compiled out of Release and does **not** certify production activation.
- **Automated artifact gate:** run `scripts/qa-release.sh` against the downloaded, published DMG.
  It validates signing/notarization and confirms that `VitrineLicenseSigningKey` exists and
  decodes to exactly 32 bytes without printing the private value. A structural pass proves only
  that the app can attempt to mint; it does not prove the live provider journey.
- **Online activation:** install that DMG on a clean Mac, open a PRO-gated action, paste the
  dedicated **live** QA license into the masked field, and activate. Confirm the paywall closes
  and a PRO-only multi-size export succeeds. Never record the raw license key in screenshots,
  shell history, logs, issue text, or the QA record.
- **Offline relaunch:** quit the app, disconnect every network interface, relaunch, and repeat a
  PRO-only action. This proves the Keychain-backed token works without Polar.
- **CLI handoff:** while still offline, exercise a capability that remains PRO even if basic
  terminal capture becomes free:

  ```sh
  printf 'let releaseQA = true\n' > /tmp/vitrine-pro-qa.swift
  /Applications/Vitrine.app/Contents/MacOS/vitrine-cli \
    multi-size /tmp/vitrine-pro-qa.swift --out /tmp/vitrine-pro-qa-cards \
    --presets twitter,opengraph
  test -s /tmp/vitrine-pro-qa-cards/vitrine-twitter.png
  test -s /tmp/vitrine-pro-qa-cards/vitrine-opengraph.png
  ```

- **Token mirror:** prove presence and permissions without reading or printing the token:

  ```sh
  token="$HOME/Library/Containers/com.johnny4young.vitrine/Data/Library/Application Support/Vitrine/pro-license.token"
  test -s "$token"
  test "$(stat -f '%Lp' "$token")" = "600"
  ```

- **Seat release:** reconnect the clean Mac, open Settings → About, choose **Deactivate This
  Mac…**, and confirm the destructive action. Confirm that Polar activation usage drops
  by one, the app returns to free, and the CLI PRO command is refused. Repeat the action against
  a dedicated QA instance that was already removed in the provider dashboard; the app must
  converge to the same local free state. Never capture the credential-bearing request.
- **Failure preservation:** activate the QA seat again, disconnect networking, and attempt
  deactivation. The UI must report that it could not reach a verdict while both app and CLI stay
  PRO. Reconnect and retry successfully. This is the fail-closed guarantee against a transient
  provider or network failure stranding a paid user.

Record the app/build version, macOS version, architecture, dedicated QA license label or a
redacted order/license identifier, and pass/fail for every step. **Never record** the license
key, embedded private signing key, or token contents. Before the first public sale — and whenever
checkout, pricing, email fulfillment, or Polar product configuration changes — also
complete a production-mode checkout from the public website and confirm the license email
arrives before using that key for the same journey.

### Current lifecycle boundary

The direct-download UI can deactivate the current Mac because new activations retain the
provider's `instanceID` and credential in a separate device-only Keychain record. Deactivation is
online and fail-closed: network/refusal leaves PRO untouched, provider success (or a conclusive
already-absent instance) clears the app token and CLI mirror, and a response from an older
suspended request cannot clear a newer activation. Polar sends the same `ResourceNotFound` 404
for a removed activation and a deleted key; both count as already absent because neither holds a
seat. Any other 404 is treated as a network failure.

Valid tokens minted before this record existed remain PRO after upgrade, but the app cannot
reconstruct their provider instance id. Settings reports that boundary instead of fabricating a
seat or silently consuming another activation. Those users release a seat through their purchase
portal or support. Existing activations that already have a Keychain `LicenseActivationRecord`
automatically backfill `pro-seat.json` at launch so a later macOS Migration Assistant transfer
adopts the valid signed container token and offers seat reactivation/release in Settings → About
once the user re-enters their license key. A clean Mac still activates again; automatic cross-device Restore, periodic
refund revocation, and background provider validation are not implemented. Do not claim those
flows as tested or supported.

### Concurrency and partial persistence

Only one activation request per app entitlement coordinator can be in flight. A second request
is refused before contacting the provider, including while the first awaits its response.
A recoverable seat record also prevents consuming another seat until cleanup completes.

Local persistence is ordered, not an atomic transaction across Keychain and the filesystem:

- If the seat record cannot be written and read back, no new token or CLI mirror is written.
  The provider may already have allocated the seat; use the purchase portal or support if no
  recovery record could be retained.
- If the token write fails, the seat record remains available for explicit deactivation.
- If the CLI mirror fails, the app attempts to remove the new token, any stale CLI mirror, and
  any stale `pro-seat.json`, while retaining the seat record.
  If that cleanup also fails, app and CLI state can differ; do not report the activation as
  successfully completed. The paywall keeps the failure visible with an explicit exit, even
  if cached PRO becomes true. Settings can retry deactivation with the retained record.
- Writing `pro-seat.json` is best-effort after the token and CLI mirror succeed; a write failure
  never rolls back a paid activation and is backfilled automatically on the next launch.

No failure path silently starts a replacement activation or deletes a different seat record.
Tests use ephemeral signing keys, in-memory stores, controlled continuations, and temporary
files. They do not certify production Keychain permissions or the published provider journey.

## Security notes

- The private key is **in the distributed binary** (embedded-key activation model). For the honor model that is
  acceptable — a determined user can extract it, the same way they could fork the open-source app.
  It is not a DRM boundary or exclusive proof that a purchase was validated by the official app.
- The signed token is stored device-only in the Keychain (`kSecAttrAccessibleAfterFirstUnlock…
  ThisDeviceOnly`) and mirrored to a `0600` file. These control local access, not copying or
  replay on another machine; the signed payload has no hardware binding.
- The raw license key and provider instance id are stored in a separate device-only Keychain
  item. The raw license key is never written to the CLI file, `pro-seat.json`, defaults,
  diagnostics, logs, screenshots, or QA records. Only the non-secret `licenseID` and
  `instanceID` identifiers are mirrored to the `0600` `pro-seat.json` container file so
  Migration Assistant recovery can target the previous Mac's seat after the user re-enters their
  license key. The app sends the license key to Polar's HTTPS activation endpoint on explicit
  activation, together with the generic instance name. It sends the key and instance id
  to the HTTPS deactivation endpoint only after explicit destructive confirmation.
- Rotating the keypair invalidates every issued token (they were signed by the old private key):
  only do it deliberately, and re-issue.

## What is already done (no action needed)

- `LicenseActivationService` + `PolarValidator` (the online check + local mint).
- Pinned Polar organization/benefit validation, including rejection of foreign, revoked, and expired keys.
- `LicenseSigningKey` (build-time private-key injection; nil ⇒ free).
- `LicenseKeyProvider.setActivation` persists a bounded secret seat record before the token;
  it writes the CLI token file only after the local entitlement verifies. Matching-record cleanup
  prevents actor reentrancy from deleting a newer activation.
- `CLIEntitlement` reads that file from the app's container path and verifies offline.
- `Entitlements.activate(licenseKey:)` wires the paywall's license field to all of the above.
- `Entitlements.deactivateLicense()` releases the recorded Polar activation and exposes
  typed, retryable outcomes to Settings without logging credentials.
- Full unit + E2E tests (`Tests/LicenseActivationTests.swift`) using a development keypair.
- Published-artifact structural QA plus a secret-safe manual activation checklist.
