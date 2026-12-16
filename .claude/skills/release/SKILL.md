---
name: release
description: Cut a new Vitrine release — agree the version, open the preparation pull request, tag its squash commit on the author's explicit OK, and verify the live release once release.yml publishes it. Run this when the user wants to ship a version (e.g. "/release 2.2.0").
disable-model-invocation: true
---

# Release Vitrine

Follow **"Routine release, step by step"** at the top of `docs/RELEASING.md`, in order. That
section is the source of truth; if anything here disagrees with it, the doc wins.

The target version comes from the argument (e.g. `/release 2.2.0`). Without one, read
`scripts/project-version.sh` and the `[Unreleased]` section of `CHANGELOG.md`, propose the
version and build, and ask.

## Guardrails

- This skill has side effects. Get the author's explicit OK in this conversation before
  pushing the tag: pushing a `vX.Y.Z` tag builds, QA-checks, and publishes an immutable
  release automatically.
- Do not block releases on manual clean-Mac QA unless the author explicitly asks for it.
- Signing and notarization happen only in `release.yml` with repository secrets. Never build
  a release DMG locally for distribution, and never read, print or enter credentials.
- Work in a git worktree; never switch branches in the author's checkout.
- No AI co-authorship or "generated-by" trailers in commits or pull requests.
- If the tree is dirty or a gate fails, stop and report rather than fixing and continuing.
