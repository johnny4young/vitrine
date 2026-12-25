#!/usr/bin/env bash
# Rebuild the vendored Highlight.js bundle and licence from the pinned npm package.
# --check compares them with the committed files instead of writing.
# The stylesheets are not touched: some differ from the package on purpose.
set -euo pipefail

VERSION="11.13.0"
# Published by npm: npm view "@highlightjs/cdn-assets@$VERSION" dist.integrity
INTEGRITY="sha512-MLjGCvvXhQmBPuCFA0UWl7FGwL8mAsHASG6XJ2PdEq2ZGy/bVwEZRejnUIWzvfbtxUFR0ULNYU0jaw6pHjYJPg=="
# Shipped languages missing from the stock file, plus mojolicious, which perl embeds.
EXTRA_GRAMMARS=(dart dockerfile elixir haskell mojolicious scala)

if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --check ]; }; then
	echo "usage: vendor-highlightjs.sh [--check]" >&2
	exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/VitrineRendering/Resources/HighlightJS"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

curl -fsSL --retry 3 -o "$TMP/package.tgz" \
	"https://registry.npmjs.org/@highlightjs/cdn-assets/-/cdn-assets-$VERSION.tgz"
actual="sha512-$(openssl dgst -sha512 -binary "$TMP/package.tgz" | base64 | tr -d '\n')"
if [ "$actual" != "$INTEGRITY" ]; then
	echo "error: cdn-assets $VERSION does not match its pinned integrity" >&2
	exit 1
fi
tar -xzf "$TMP/package.tgz" -C "$TMP"

parts=("$TMP/package/highlight.min.js")
for name in "${EXTRA_GRAMMARS[@]}"; do
	parts+=("$TMP/package/languages/$name.min.js")
done
for file in "${parts[@]}" "$TMP/package/LICENSE"; do
	if [ ! -s "$file" ]; then
		echo "error: ${file#"$TMP/"} is missing or empty in cdn-assets $VERSION" >&2
		exit 1
	fi
done
cat "${parts[@]}" >"$TMP/highlight.min.js"

if [ "$#" -eq 1 ]; then
	cmp "$TMP/highlight.min.js" "$DEST/highlight.min.js"
	cmp "$TMP/package/LICENSE" "$DEST/LICENSE"
	echo "The vendored Highlight.js $VERSION matches the pinned npm package."
else
	cp "$TMP/highlight.min.js" "$TMP/package/LICENSE" "$DEST/"
	echo "Vendored Highlight.js $VERSION."
fi
