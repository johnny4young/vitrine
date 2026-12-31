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
   → if the app cannot use or record the seat that check created, it releases it once, best effort
   → on success the app mints a LicenseToken and signs it LOCALLY with the build-injected
     private key (LicenseSigningKey.embedded)
   → LicenseKeyProvider stores the signed token plus a separate local Keychain record
     containing the provider instance id and credential, then mirrors only the signed token
     to the CLI file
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
preflight fails when any is missing, when `VITRINE_POLAR_CHECKOUT_URL` is not `https://`, or when
`PUBLIC_POLAR_CHECKOUT_PRO` is not an `https://buy.polar.sh/` link (the website drops any other
value).

## Step 4 — Polar product contract

1. Keep **Vitrine PRO** a one-time purchase structured as a **perpetual PRO license + 1 year of
   included updates** (optional renewal after 12 months; no auto-renewing subscription). The
   website currently advertises **$19.99** as the Early Adopter price through March 15, 2027 and
   a **$25** regular price; the public checkout must agree before any claim changes. Never
   model the update year with an `expires_at` on the license key or benefit: activation rejects
   any key whose `expires_at` has passed, which would break the perpetual promise.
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
   fails closed, and the app releases the seat that the rejected activation created.
5. A bundle of several apps must attach each app's **existing** License Keys benefit. A new benefit
   has another id, so Vitrine would report that the key isn't for Vitrine PRO and release the seat.
   Name the app in each benefit's description, and in its key prefix for new keys, so the email and
   the customer portal show which key belongs to which app.
6. Both activation and deactivation requests pin `Polar-Version` to `PolarConfiguration.apiVersion`
   (`2026-10`). Rotate the pinned quarterly release before Polar retires it (~6 months after it
   becomes Current); an unexpected `HTTP 404` without `ResourceNotFound` is treated as a service
   error rather than an invalid license key.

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
- **Key of another app:** paste a dedicated QA key of a sibling app. Confirm that the paywall says
  the key isn't for Vitrine PRO and that the key's activation usage in Polar returns to its
  earlier value. With a sibling key that has no activations left, Polar refuses before it names
  the product, so confirm that the limit message also asks to check the key.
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
provider's `instanceID` and credential in a separate local Keychain record. Deactivation is
online and fail-closed: network/refusal leaves PRO untouched, provider success (or a conclusive
already-absent instance) clears the app token and CLI mirror, and a response from an older
suspended request cannot clear a newer activation. Polar sends the same `ResourceNotFound` 404
for a removed activation and a deleted key; both count as already absent because neither holds a
seat. Any other 404 is treated as a network failure.

Valid tokens minted before this record existed remain PRO after upgrade, but the app cannot
reconstruct their provider instance id. Settings reports that boundary instead of fabricating a
seat or silently consuming another activation. Those users release a seat through their purchase
portal or support. A clean Mac still activates again; automatic cross-device Restore, periodic
refund revocation, and background provider validation are not implemented. A Migration Assistant
transfer has not been tested either. Do not claim those flows as tested or supported.

### Concurrency and partial persistence

Only one activation request per app entitlement coordinator can be in flight. A second request
is refused before contacting the provider, including while the first awaits its response.
A recoverable seat record also prevents consuming another seat until cleanup completes.

Local persistence is ordered, not an atomic transaction across Keychain and the filesystem:

- If the seat record cannot be written and read back, no new token or CLI mirror is written.
  The provider already allocated the seat, so the app releases it once before reporting the
  failure, but only when it is certain that no record was stored. Use the purchase portal or
  support if that release fails, or if the activation response never arrived.
- An unreadable Keychain never counts as "no record". Before the request it stops the activation
  or deactivation, and nothing is sent. The one exception is a readable record whose token cannot
  be read: deactivation continues and deletes that token without reading it. If the Keychain
  locks during an activation request, nothing is written and the new seat is released. If it locks
  after the record write, the seat is kept, because releasing it could leave PRO unlocked
  without a seat.
- Opening Settings > About, or trying to activate again, reads the Keychain again: a stored license
  unlocks PRO and writes a missing CLI mirror, and a record alone can be released there. Until
  then, PRO that was already active stays active, and a failed read is logged with its status only.
- If the seat was released but its token cannot be read or deleted, PRO locks. When the token can be
  read again, PRO returns until a deactivation retry deletes it.
- If the token write fails, the seat record remains available for explicit deactivation.
- If the CLI mirror fails, the app attempts to remove the new token and retains the seat record.
  If that cleanup also fails, app and CLI state can differ; do not report the activation as
  successfully completed. The paywall keeps the failure visible with an explicit exit, even
  if cached PRO becomes true. Settings can retry deactivation with the retained record.

No failure path silently starts a replacement activation or deletes a different seat record.
Tests use ephemeral signing keys, in-memory stores, controlled continuations, and temporary
files. They do not certify production Keychain permissions or the published provider journey.

## Security notes

- The private key is **in the distributed binary** (embedded-key activation model). For the honor model that is
  acceptable — a determined user can extract it, the same way they could fork the open-source app.
  It is not a DRM boundary or exclusive proof that a purchase was validated by the official app.
- The signed token is stored in the macOS Keychain, without iCloud sync, and mirrored to a `0600`
  file. The item requests `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, but macOS applies
  that attribute only to synchronizable or data-protection Keychain items, and this one is
  neither. Do not rely on it to keep the item on one Mac. Storage controls local access, not
  copying or replay on another machine; the signed payload has no hardware binding.
- The raw license key and provider instance id are stored in a separate Keychain item with the
  same limits. They are never mirrored to the CLI file, defaults, diagnostics, logs, screenshots, or QA
  records. The app sends the license key to Polar's HTTPS activation endpoint on explicit
  activation, together with the generic instance name. It sends a key and instance id to
  the HTTPS deactivation endpoint only after explicit destructive confirmation, or once, right
  after an activation, to release the seat that activation created and the app could not keep.
- Rotating the keypair invalidates every issued token (they were signed by the old private key):
  only do it deliberately, and re-issue.

## What is already done (no action needed)

- `LicenseActivationService` + `PolarValidator` (the online check + local mint).
- Pinned Polar organization/benefit validation, including rejection of foreign, revoked, and expired
  keys and release of the seat a rejected activation created.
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
