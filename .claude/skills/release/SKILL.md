---
name: release
description: Cut a new Vitrine release — agree the version, open the preparation pull request, tag its squash commit, verify the signed candidate, and promote it only on the author's explicit OK. Run this when the user wants to ship a version (e.g. "/release 2.2.0").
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
  pushing the tag, and again before dispatching the promotion: a published release is
  immutable.
- Never type `CLEAN-MAC-QA-PASSED` unless the author has confirmed the clean-Mac QA passed.
- Signing and notarization happen only in `release.yml` with repository secrets. Never build
  a release DMG locally for distribution, and never read, print or enter credentials.
- Work in a git worktree; never switch branches in the author's checkout.
- No AI co-authorship or "generated-by" trailers in commits or pull requests.
- If the tree is dirty or a gate fails, stop and report rather than fixing and continuing.
