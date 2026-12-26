#!/usr/bin/env bash
# Rebuild the vendored Highlight.js bundle and licence from the pinned npm packages.
# --check compares them with the committed files instead of writing.
# The stylesheets are not touched: some differ from the package on purpose.
set -euo pipefail

VERSION="11.13.0"
# Published by npm: npm view "@highlightjs/cdn-assets@$VERSION" dist.integrity
INTEGRITY="sha512-MLjGCvvXhQmBPuCFA0UWl7FGwL8mAsHASG6XJ2PdEq2ZGy/bVwEZRejnUIWzvfbtxUFR0ULNYU0jaw6pHjYJPg=="
# Shipped languages missing from the stock file, the ones that xml and perl embed, and the ones that
# only Plain Text detection uses: erlang, nginx and vim.
EXTRA_GRAMMARS=(dockerfile elixir erlang handlebars haskell mojolicious nginx scala vim)
# These take colors away from ordinary code in newer releases. Registered last, the older ones
# replace the stock ones. highlightjs-patch.js then changes single rules of the bundle.
HELD_VERSION="11.11.1"
HELD_INTEGRITY="sha512-VEPdHzwelZ12hEX18BHduqxMZGolcUsrbeokHYxOUIm8X2+M7nx5QPtPeQgRxR9XjhdLv4/7DD5BWOlSrJ3k7Q=="
HELD_GRAMMARS=(dart java python ruby swift xml)

if [ "$#" -gt 1 ] || { [ "$#" -eq 1 ] && [ "$1" != --check ]; }; then
	echo "usage: vendor-highlightjs.sh [--check]" >&2
	exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/VitrineRendering/Resources/HighlightJS"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Downloads one package version, checks its integrity and unpacks it into $TMP/<version>.
fetch() {
	local version="$1" integrity="$2" actual
	mkdir "$TMP/$version"
	if ! curl -fsSL --retry 3 -o "$TMP/$version.tgz" \
		"https://registry.npmjs.org/@highlightjs/cdn-assets/-/cdn-assets-$version.tgz"; then
		echo "error: failed to fetch cdn-assets $version" >&2
		exit 1
	fi
	actual="sha512-$(openssl dgst -sha512 -binary "$TMP/$version.tgz" | base64 | tr -d '\n')"
	if [ "$actual" != "$integrity" ]; then
		echo "error: cdn-assets $version does not match its pinned integrity" >&2
		exit 1
	fi
	tar -xzf "$TMP/$version.tgz" -C "$TMP/$version"
}
fetch "$VERSION" "$INTEGRITY"
fetch "$HELD_VERSION" "$HELD_INTEGRITY"

parts=("$TMP/$VERSION/package/highlight.min.js")
for name in "${EXTRA_GRAMMARS[@]}"; do
	parts+=("$TMP/$VERSION/package/languages/$name.min.js")
done
for name in "${HELD_GRAMMARS[@]}"; do
	parts+=("$TMP/$HELD_VERSION/package/languages/$name.min.js")
done
for file in "${parts[@]}" "$TMP/$VERSION/package/LICENSE"; do
	if [ ! -s "$file" ]; then
		echo "error: ${file#"$TMP/"} is missing or empty" >&2
		exit 1
	fi
done
cat "${parts[@]}" "$ROOT/scripts/highlightjs-patch.js" >"$TMP/highlight.min.js"
# The patch throws when a grammar no longer has the rule it replaces.
if ! node "$TMP/highlight.min.js"; then
	echo "error: the patched Highlight.js bundle does not load in node" >&2
	exit 1
fi

if [ "$#" -eq 1 ]; then
	if ! cmp "$TMP/highlight.min.js" "$DEST/highlight.min.js" \
		|| ! cmp "$TMP/$VERSION/package/LICENSE" "$DEST/LICENSE"; then
		echo "error: the vendored Highlight.js $VERSION differs from the pinned npm packages" >&2
		exit 1
	fi
	echo "The vendored Highlight.js $VERSION matches the pinned npm packages."
else
	cp "$TMP/highlight.min.js" "$TMP/$VERSION/package/LICENSE" "$DEST/"
	echo "Vendored Highlight.js $VERSION."
fi
