#!/usr/bin/env bash
# Black-box fixtures for the website deploy decision; a fake gh stands in for the API.
set -euo pipefail
decision="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/site-deploy-decision.sh"
directory="$(mktemp -d "${TMPDIR:-/tmp}/vitrine-site-deploy.XXXXXX")"
trap 'rm -rf "$directory"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GITHUB_REPOSITORY=owner/repo
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT

# FAKE_LATEST names the latest published release; empty is a 404.
mkdir "$directory/bin" "$directory/hooks"
cat > "$directory/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "$1" = api ] && [ "$2" = repos/owner/repo/releases/latest ] || exit 2
if [ -n "${FAKE_API_ERROR:-}" ]; then printf 'gh: %s\n' "$FAKE_API_ERROR" >&2; exit 1; fi
[ -n "${FAKE_LATEST:-}" ] || { printf 'gh: Not Found (HTTP 404)\n' >&2; exit 1; }
printf '%s\n' "$FAKE_LATEST"
FAKE
chmod +x "$directory/bin/gh"
export PATH="$directory/bin:$PATH"

mkdir "$directory/repo"
cd "$directory/repo"
git init --quiet -b main
git config user.name 'Site Deploy Tests'
git config user.email 'site-deploy@example.invalid'
git config commit.gpgsign false
git config core.hooksPath "$directory/hooks"
mkdir -p Vitrine site/src
printf '    MARKETING_VERSION: "1.3.0"\n' > project.yml
printf 'app\n' > Vitrine/App.swift
printf 'page\n' > site/src/index.astro
git add -A
git commit --quiet -m 'Fixture'
# The fixture is its own origin, so `main` is whatever the scenario last committed.
git remote add origin "$directory/repo"

cases=0
check() {
    local label="$1" expected_status="$2" expected_output="$3" summary="$4" status=0
    shift 4
    "$BASH" "$decision" "$@" > "$directory/stdout" 2> "$directory/stderr" || status=$?
    [ "$status" = "$expected_status" ] || {
        printf 'FAIL: %s (exit %s, expected %s)\n' "$label" "$status" "$expected_status" >&2
        cat "$directory/stderr" >&2
        exit 1
    }
    : > "$directory/expected"
    if [ -n "$expected_output" ]; then printf '%s\n' "$expected_output" > "$directory/expected"; fi
    cmp -s "$directory/expected" "$directory/stdout" || {
        printf 'FAIL: %s (stdout protocol)\n' "$label" >&2
        cat "$directory/stdout" >&2
        exit 1
    }
    [ -z "$summary" ] || grep -qF -- "$summary" "$directory/stderr" || {
        printf 'FAIL: %s (missing "%s")\n' "$label" "$summary" >&2
        cat "$directory/stderr" >&2
        exit 1
    }
    cases=$((cases + 1))
}
change() {
    printf 'changed\n' >> site/src/index.astro
    git add -A
    git commit --quiet -m 'Change fixture'
}

# The site follows main's tip whatever project.yml names, published or not.
export FAKE_LATEST=v1.2.0 SITE_RELEASED_VERSION=1.2.0
check 'main at its tip' 0 deploy=true 'Production deploys from main'
FAKE_LATEST=v1.3.0 check 'release published mid-run' 0 deploy=false 'was published after'
SITE_RELEASED_VERSION='' check 'no built version' 1 '' 'SITE_RELEASED_VERSION'
FAKE_API_ERROR='Server Error (HTTP 500)' check 'API failure at deploy' 1 '' 'HTTP 500'
GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/tags/v1.2.0 \
    check 'any trigger deploys main' 0 deploy=true 'Production deploys from main'

behind="$(git rev-parse HEAD)"
change
git checkout --quiet --detach "$behind"
check 'run behind main' 0 deploy=false 'main has moved to'
git remote set-url origin "$directory/missing"
check 'unreachable origin' 1 '' 'Could not read main'
git remote set-url origin "$directory/repo"
git checkout --quiet main

summary="$directory/summary.md"
GITHUB_STEP_SUMMARY="$summary" check 'summary file' 0 deploy=true 'Production deploys'
grep -qF 'Production deploys from main' "$summary" || {
    printf 'FAIL: summary file (step summary not written)\n' >&2
    exit 1
}
cases=$((cases + 1))

# The released version comes from the newest public release, never from project.yml.
FAKE_LATEST=v1.2.0 check 'released version' 0 SITE_RELEASED_VERSION=1.2.0 '' --released-version
FAKE_LATEST='' check 'no published release' 1 '' 'Could not read the latest' --released-version
FAKE_LATEST=v1.2.0 FAKE_API_ERROR='Server Error (HTTP 500)' \
    check 'API failure' 1 '' 'HTTP 500' --released-version
for tag in 1.2.0 v1.2 v1.2.0-beta.1 v01.2.0 ''; do
    FAKE_LATEST="${tag:-null}" check "malformed tag ${tag:-null}" 1 '' 'is not vX.Y.Z' --released-version
done

status=0
"$BASH" "$decision" --repository > /dev/null 2>&1 || status=$?
[ "$status" = 2 ] || { printf 'FAIL: missing option value (exit %s)\n' "$status" >&2; exit 1; }
status=0
GITHUB_REPOSITORY='' "$BASH" "$decision" --released-version > /dev/null 2>&1 || status=$?
[ "$status" = 2 ] || { printf 'FAIL: released version without a repository (exit %s)\n' "$status" >&2; exit 1; }
cases=$((cases + 2))

printf 'site-deploy-decision self-test: %s cases passed\n' "$cases"
