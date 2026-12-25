#!/usr/bin/env bash
# Black-box fixtures for the dependency freshness check; stubs curl and git, never the network.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
directory="$(mktemp -d "${TMPDIR:-/tmp}/vitrine-dependency-freshness.XXXXXX")"
trap 'rm -rf "$directory"' EXIT

mkdir -p "$directory/repo/scripts" "$directory/bin"
cp "$root"/scripts/check-dependency-freshness.sh "$root"/scripts/*-version.env "$directory/repo/scripts/"
cp "$root/project.yml" "$directory/repo/"

# Give every pin a version of its own, so a drift report for one never counts for another.
# Bash lists the variables, however the file assigns them. One is a pin if its name ends in
# VERSION or its value is a version or a commit; a URL or an archive name built from one is not.
pins=()
for file in "$directory"/repo/scripts/*-version.env; do
    found=0
    for name in $(env -i "$BASH" --norc -c '
        set -a; . "$1"; for name in $(compgen -e); do echo "$name=${!name}"; done' _ "$file" \
        | grep -Ev '^(_|PWD|OLDPWD|SHLVL)=' \
        | grep -E '^[^=]*(VERSION=|=(v?[0-9]+(\.[0-9A-Za-z+-]+)*|[0-9a-f]{40})$)' \
        | cut -d= -f1); do
        pins+=("$name")
        found=1
        printf '\n%s="0.0.%s"\n' "$name" "${#pins[@]}" >> "$file"
    done
    [ "$found" -eq 1 ] || { echo "FAIL: no version pin in ${file##*/}" >&2; exit 1; }
done
# A package pinned any other way has no version that the freshness check could compare.
sed -n '/^packages:/,/^[^[:space:]#]/p' "$root/project.yml" | sed 's/#.*//' > "$directory/packages"
remote="$(grep -cE '(^|[[:space:]{,])(url|github):' "$directory/packages" || :)"
exact="$(grep -c 'exactVersion:' "$directory/packages" || :)"
[ "$exact" -gt 0 ] && [ "$exact" -eq "$remote" ] || {
    echo "FAIL: $exact of $remote remote packages in project.yml have an exactVersion pin" >&2
    exit 1
}
package_lines="$(sed -n '/exactVersion:/=' "$directory/repo/project.yml")"
for line in $package_lines; do
    pins+=("project.yml:$line")
    sed "${line}s/exactVersion:.*/exactVersion: \"0.0.${#pins[@]}\"/" \
        "$directory/repo/project.yml" > "$directory/project.yml"
    mv "$directory/project.yml" "$directory/repo/project.yml"
done

# Highlight.js is a committed bundle whose own script compares it with npm; stub that script.
pins+=("highlight.min.js")
bundle="$directory/repo/VitrineRendering/Resources/HighlightJS/highlight.min.js"
mkdir -p "$(dirname "$bundle")"
printf '/*!\n  Highlight.js v0.0.%s (git: 0)\n*/\n' "${#pins[@]}" > "$bundle"
cat > "$directory/repo/scripts/vendor-highlightjs.sh" <<'STUB'
#!/usr/bin/env bash
[ "$*" = --check ] || { echo "stub vendor-highlightjs: unexpected arguments: $*" >&2; exit 64; }
[ "$TAMPERED" != Highlight.js ]
STUB
chmod +x "$directory/repo/scripts/vendor-highlightjs.sh"

# Answers come from the copied pins, so a routine bump never edits these fixtures.
# LATEST is the version every upstream reports, TAMPERED the pin with a wrong digest.
cat > "$directory/bin/pins.sh" <<'STUB'
for pin in "$FIXTURE_REPO"/scripts/*-version.env; do . "$pin"; done
wrong="$(printf '0%.0s' {1..64})"
digest_for() { if [ "$TAMPERED" = "$1" ]; then echo "$wrong"; else echo "$2"; fi; }
STUB

cat > "$directory/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/pins.sh"
for url in "$@"; do :; done
release() {
    printf '{"tag_name":"%s","assets":[{"name":"%s","digest":"sha256:%s"}]}\n' "$1" "$2" "$3"
}
api=https://api.github.com/repos
sparkle="$(digest_for Sparkle "$SPARKLE_TARBALL_SHA256")"
xcodegen="$(digest_for XcodeGen "$XCODEGEN_ARCHIVE_SHA256")"
sparkle_latest="${LATEST:-$SPARKLE_VERSION}"
case "$url" in
"$api/yonaskolb/XcodeGen/releases/tags/$XCODEGEN_VERSION")
    release "$XCODEGEN_VERSION" xcodegen.zip "$xcodegen" ;;
"$api/yonaskolb/XcodeGen/releases/latest")
    release "${LATEST:-$XCODEGEN_VERSION}" xcodegen.zip "$xcodegen" ;;
"$api/sparkle-project/Sparkle/releases/tags/$SPARKLE_VERSION")
    release "$SPARKLE_VERSION" "Sparkle-$SPARKLE_VERSION.tar.xz" "$sparkle" ;;
"$api/sparkle-project/Sparkle/releases/latest")
    release "$sparkle_latest" "Sparkle-$sparkle_latest.tar.xz" "$sparkle" ;;
"$api/sindresorhus/KeyboardShortcuts/releases/latest")
    pinned="$(sed -n '/^  KeyboardShortcuts:/,/exactVersion/s/.*exactVersion: "\(.*\)".*/\1/p' \
        "$FIXTURE_REPO/project.yml")"
    release "${LATEST:-$pinned}" unused unused ;;
"$api/highlightjs/highlight.js/releases/latest")
    pinned="$(sed -nE 's/^ *Highlight\.js v([0-9.]+) .*/\1/p' \
        "$FIXTURE_REPO/VitrineRendering/Resources/HighlightJS/highlight.min.js")"
    release "${LATEST:-$pinned}" unused unused ;;
"https://release.files.ghostty.org/libghostty-vt/$GHOSTTY_VT_VERSION/SHA256SUMS")
    printf '%s  ghostty-vt-%s.xcframework.zip\n' \
        "$(digest_for libghostty-vt "$GHOSTTY_VT_ARCHIVE_SHA256")" "$GHOSTTY_VT_VERSION" ;;
*) echo "stub curl: unexpected request: $*" >&2; exit 64 ;;
esac
STUB

cat > "$directory/bin/git" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/pins.sh"
[ "$*" = 'ls-remote --tags --refs https://github.com/ghostty-org/ghostty vt-*' ] || {
    echo "stub git: unexpected command: $*" >&2
    exit 64
}
[ "$VT_TAGS" != unreachable ] || exit 128
for tag in ${VT_TAGS:-vt-${LATEST:-$GHOSTTY_VT_VERSION}}; do
    printf '%040d\trefs/tags/%s\n' 0 "$tag"
done
STUB
chmod +x "$directory/bin/curl" "$directory/bin/git"

checks=0
failures=0
fail() {
    printf 'FAIL: %s: %s\n' "$label" "$1" >&2
    failures=$((failures + 1))
}
expect_line() {
    checks=$((checks + 1))
    grep -Eq -- "$1" "$directory/output" || fail "no line matches: $1"
}
reject_line() {
    checks=$((checks + 1))
    if grep -Eq -- "$1" "$directory/output"; then fail "unexpected line matches: $1"; fi
}
# run <label> <ok|error> <LATEST> <TAMPERED> <VT_TAGS>
run() {
    local status=0
    label="$1"
    env PATH="$directory/bin:$PATH" FIXTURE_REPO="$directory/repo" LATEST="$3" TAMPERED="$4" \
        VT_TAGS="$5" GITHUB_STEP_SUMMARY='' GH_TOKEN='' \
        "$BASH" "$directory/repo/scripts/check-dependency-freshness.sh" \
        > "$directory/output" 2>&1 || status=$?
    checks=$((checks + 1))
    case "$2:$status" in
    ok:0 | error:[1-9]*) ;;
    *) fail "exit $status, expected $2" ;;
    esac
    # The last check in the script: proves no stub mistake aborted the run early.
    expect_line '^(error: the vendored )?Highlight\.js '
}

run 'everything current' ok '' '' ''
reject_line '::warning::'
expect_line '^libghostty-vt .* are current\.$'

run 'every upstream newer' ok 99.0.0 '' ''
for index in "${!pins[@]}"; do
    label="drift report for ${pins[$index]}"
    expect_line "^::warning::.* pin 0\\.0\\.$((index + 1)) is behind "
done

for name in XcodeGen Sparkle libghostty-vt; do
    run "wrong $name digest on a pin that is also behind" error 99.0.0 "$name" ''
    expect_line "^error: $name .* checksum differs from its published release asset$"
done

run 'Highlight.js bundle that differs from npm and is also behind' error 99.0.0 Highlight.js ''
expect_line '^error: the vendored Highlight\.js .* could not be verified$'

run 'newest stable vt tag' ok '' '' 'vt-1.10.0 vt-1.9.0 vt-2.0.0-rc1 v9.9.9'
expect_line '^::warning::libghostty-vt pin .* is behind the latest release 1\.10\.0$'

for tags in unreachable 'vt-2.0.0-rc1 v9.9.9'; do
    run "vt tag lookup: $tags" error '' '' "$tags"
    expect_line '^error: .*libghostty-vt.* tag'
    reject_line '^libghostty-vt .*current'
done

[ "$failures" -eq 0 ] || exit 1
printf 'dependency freshness fixtures passed (%s checks).\n' "$checks"
