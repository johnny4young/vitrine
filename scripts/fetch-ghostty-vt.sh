#!/usr/bin/env bash
# Fetch ghostty-vt.xcframework into Vendor/ for terminal emulation.
#
# Verified against the pinned SHA-256 checksum in scripts/ghostty-vt-version.env so
# local builds and CI stay deterministic without requiring a Zig toolchain.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$REPO_ROOT/scripts/ghostty-vt-version.env"

VENDOR="$REPO_ROOT/Vendor"
FRAMEWORK="$VENDOR/ghostty-vt.xcframework"
STAMP="$VENDOR/.ghostty-vt-version"

if [ -d "$FRAMEWORK" ]; then
	if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$GHOSTTY_VT_VERSION" ]; then
		echo "==> ghostty-vt.xcframework $GHOSTTY_VT_VERSION already present in Vendor/ (skipping fetch)"
		exit 0
	fi
	echo "==> Vendor/ghostty-vt.xcframework is not the pinned $GHOSTTY_VT_VERSION (stamp: $(cat "$STAMP" 2>/dev/null || echo none)) — re-fetching"
	rm -rf "$FRAMEWORK" "$STAMP"
fi

echo "==> Fetching libghostty-vt $GHOSTTY_VT_VERSION XCFramework into Vendor/"
mkdir -p "$VENDOR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

URL="https://release.files.ghostty.org/libghostty-vt/${GHOSTTY_VT_VERSION}/ghostty-vt-${GHOSTTY_VT_VERSION}.xcframework.zip"
curl -fsSL --retry 3 --retry-delay 2 -o "$TMP/ghostty-vt.xcframework.zip" "$URL"
echo "${GHOSTTY_VT_ARCHIVE_SHA256}  $TMP/ghostty-vt.xcframework.zip" | shasum -a 256 -c -

unzip -q "$TMP/ghostty-vt.xcframework.zip" -d "$TMP/unpacked"
cp -R "$TMP/unpacked/ghostty-vt.xcframework" "$FRAMEWORK"
printf '%s' "$GHOSTTY_VT_VERSION" > "$STAMP"
echo "==> ghostty-vt.xcframework $GHOSTTY_VT_VERSION staged in Vendor/"
