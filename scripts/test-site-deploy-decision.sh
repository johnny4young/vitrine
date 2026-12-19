#!/usr/bin/env bash
# Black-box fixtures for the website deploy decision; a fake gh stands in for the API.
set -euo pipefail
decision="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/site-deploy-decision.sh"
directory="$(mktemp -d "${TMPDIR:-/tmp}/vitrine-site-deploy.XXXXXX")"
trap 'rm -rf "$directory"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GITHUB_REPOSITORY=owner/repo
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT

# FAKE_PUBLISHED names the published stable release; any other release is a 404.
mkdir "$directory/bin" "$directory/hooks"
cat > "$directory/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "$1" = api ] || exit 2
if [ -n "${FAKE_API_ERROR:-}" ]; then printf 'gh: %s\n' "$FAKE_API_ERROR" >&2; exit 1; fi
case "$2" in
    "repos/owner/repo/releases/tags/${FAKE_PUBLISHED:-none}") printf '%s\n' "$FAKE_PUBLISHED" ;;
    *) printf 'gh: Not Found (HTTP 404)\n' >&2; exit 1 ;;
esac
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
printf '    MARKETING_VERSION: "1.2.0"\n    CURRENT_PROJECT_VERSION: "7"\n' > project.yml
printf 'app\n' > Vitrine/App.swift
printf 'page\n' > site/src/index.astro
git add -A
git commit --quiet -m 'Release fixture'
# The fixture is its own origin, so `main` is whatever the scenario last committed.
git remote add origin "$directory/repo"

cases=0
check() {
    local label="$1" expected_status="$2" expected_output="$3" summary="$4" status=0
    shift 4
    "$BASH" "$decision" --project project.yml "$@" > "$directory/stdout" 2> "$directory/stderr" \
        || status=$?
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
    grep -qF -- "$summary" "$directory/stderr" || {
        printf 'FAIL: %s (missing "%s")\n' "$label" "$summary" >&2
        cat "$directory/stderr" >&2
        exit 1
    }
    cases=$((cases + 1))
}
change() {
    local path
    for path in "$@"; do
        mkdir -p "$(dirname "$path")"
        printf 'changed\n' >> "$path"
    done
    git add -A
    git commit --quiet -m 'Change fixture'
}

export FAKE_PUBLISHED=v1.2.0

check 'main at a published version' 0 published=true 'Production deploys from main'

# The site no longer waits for a release: app work on main does not hold it back.
change site/src/index.astro Vitrine/App.swift VitrineCLI/main.swift CHANGELOG.md
check 'main ahead of the release' 0 published=true 'v1.2.0 is published'
GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REF=refs/heads/feature \
    check 'any trigger deploys main' 0 published=true 'Production deploys from main'

# A bumped version stays off production until its release is public.
FAKE_PUBLISHED='' check 'unpublished version' 0 published=false 'v1.2.0 is not a published'
FAKE_API_ERROR='Server Error (HTTP 500)' check 'API failure' 1 '' 'HTTP 500'

behind="$(git rev-parse HEAD)"
change site/src/index.astro
git checkout --quiet --detach "$behind"
check 'run behind main' 0 published=false 'main has moved to'
git remote set-url origin "$directory/missing"
check 'unreachable origin' 1 '' 'Could not read main'
git remote set-url origin "$directory/repo"
git checkout --quiet main

cp project.yml "$directory/project.yml"
printf 'name: Vitrine\n' > project.yml
check 'unreadable version' 1 '' 'MARKETING_VERSION'
cp "$directory/project.yml" project.yml

summary="$directory/summary.md"
GITHUB_STEP_SUMMARY="$summary" check 'summary file' 0 published=true 'Production deploys'
grep -qF 'v1.2.0 is published' "$summary" || {
    printf 'FAIL: summary file (step summary not written)\n' >&2
    exit 1
}
cases=$((cases + 1))

status=0
"$BASH" "$decision" --project > /dev/null 2>&1 || status=$?
[ "$status" = 2 ] || { printf 'FAIL: missing option value (exit %s)\n' "$status" >&2; exit 1; }
cases=$((cases + 1))

printf 'site-deploy-decision self-test: %s cases passed\n' "$cases"
