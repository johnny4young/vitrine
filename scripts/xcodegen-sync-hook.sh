#!/usr/bin/env bash
# PostToolUse hook: when project.yml (the XcodeGen source of truth) is edited,
# regenerate Vitrine.xcodeproj so the generated project never drifts out of sync.
# Reads the Claude Code hook payload from stdin. The edit has already happened, so
# exit 2 only tells Claude Code that regeneration failed and why.
set -uo pipefail

payload="$(cat)"
file="$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"

[ -n "$file" ] || exit 0
[ "$(basename "$file")" = "project.yml" ] || exit 0

cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0

# `make project` also checks the pinned XcodeGen version.
if ! out="$(make project 2>&1)"; then
  echo "Vitrine.xcodeproj was not regenerated:" >&2
  printf '%s\n' "$out" | tail -5 >&2
  exit 2
fi
exit 0
