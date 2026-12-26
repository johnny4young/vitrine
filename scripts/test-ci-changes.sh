#!/usr/bin/env bash
# Black-box parity fixtures for the classifier; never starts Python or the app.
set -euo pipefail
classifier="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/classify-ci-changes.sh"
directory="$(mktemp -d "${TMPDIR:-/tmp}/vitrine-ci-changes.XXXXXX")"
trap 'rm -rf "$directory"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

mkdir "$directory/repo" "$directory/hooks"
cd "$directory/repo"
git init --quiet
git config user.name 'CI Classifier Tests'
git config user.email 'ci-classifier@example.invalid'
git config commit.gpgsign false
git config core.hooksPath "$directory/hooks"
git config core.quotePath true
mkdir -p docs Vitrine/Resources
printf 'initial\n' > Vitrine/App.swift
printf 'initial\n' > Vitrine/Resources/README.md
git add .
git commit --quiet -m 'Initial synthetic files'

expected_block() {
    printf 'app=%s\nsite=%s\nrepo_tests_only=%s\nui_tests_only=%s\nsequoia=%s' "$1" "$2" "$3" "$4" "$5"
}

cases=0
check() {
    local label="$1" expected_status="$2" expected_output="$3" status=0
    shift 3
    "$BASH" "$classifier" "$@" > "$directory/stdout" 2> "$directory/stderr" || status=$?
    [ "$status" = "$expected_status" ] || {
        printf 'FAIL: %s (exit %s, expected %s)\n' "$label" "$status" "$expected_status" >&2
        cat "$directory/stderr" >&2
        exit 1
    }
    : > "$directory/expected"
    if [ -n "$expected_output" ]; then printf '%s\n' "$expected_output" > "$directory/expected"; fi
    cmp -s "$directory/expected" "$directory/stdout" || {
        printf 'FAIL: %s (stdout protocol)\n--- expected ---\n' "$label" >&2
        cat "$directory/expected" >&2
        printf -- '--- actual ---\n' >&2
        cat "$directory/stdout" >&2
        exit 1
    }
    [ -s "$directory/stderr" ] || { printf 'FAIL: %s (missing diagnostic)\n' "$label" >&2; exit 1; }
    cases=$((cases + 1))
}

commit() {
    git add -A
    git commit --quiet -m 'Update synthetic fixture'
}

FULL="$(expected_block true true false false true)"
APP_ONLY="$(expected_block true false false false false)"
APP_SEQUOIA="$(expected_block true false false false true)"
DOCS_ONLY="$(expected_block false false false false false)"
SITE_ONLY="$(expected_block false true false false false)"
REPO_ONLY="$(expected_block true false true false false)"
REPO_SITE="$(expected_block true true true false false)"
APP_SITE="$(expected_block true true false false false)"
UI_ONLY="$(expected_block true false false true false)"

base="$(git rev-parse HEAD)"
mkdir -p .github/ISSUE_TEMPLATE .design-sync .claude .agents .github/workflows
printf 'docs\n' > docs/RELEASING.md
printf 'readme\n' > README.md
printf 'license\n' > LICENSE
printf 'template\n' > .github/ISSUE_TEMPLATE/bug.md
printf 'pr template\n' > .github/PULL_REQUEST_TEMPLATE.md
printf 'design\n' > .design-sync/note.md
printf 'hook\n' > .claude/settings.json
printf 'skill\n' > .agents/note.md
commit
check 'docs and tooling only' 0 "$DOCS_ONLY" --event pull_request --base "$base"
check 'push' 0 "$FULL" --event push --base "$base"
check 'schedule' 0 "$FULL" --event schedule --base "$base"

base="$(git rev-parse HEAD)"
mkdir -p site/src/i18n
printf 'site\n' > site/src/i18n/content.ts
commit
check 'site only' 0 "$SITE_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'help\n' > docs/HELP.md
printf 'changed app\n' > Vitrine/App.swift
commit
check 'docs plus app' 0 "$APP_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
mkdir -p Vitrine/Editor
printf 'drafter\n' > Vitrine/Editor/AlternativeTextModelDrafter.swift
commit
check 'Sequoia fallback triggers macos-15' 0 "$APP_SEQUOIA" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'project\n' > project.yml
commit
check 'project.yml runs full app plus Sequoia' 0 "$APP_SEQUOIA" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
mkdir -p scripts RepositoryTests
printf 'fixture\n' > scripts/check-perf.py
printf 'test\n' > RepositoryTests/WorkflowConfigurationTests.swift
printf 'sanitizers\n' > .github/workflows/sanitizers.yml
commit
check 'repo contracts and scripts only' 0 "$REPO_ONLY" --event pull_request --base "$base"

check_alone() {
    base="$(git rev-parse HEAD)"
    printf 'guarded\n' > "$1"
    commit
    check "$1 runs its guards" 0 "$2" --event pull_request --base "$base"
}
for path in .github/dependabot.yml ruff.toml \
    .github/workflows/{centinela,centinela-execute,dependency-freshness}.yml; do
    check_alone "$path" "$REPO_ONLY"
done
check_alone .github/workflows/deploy-site.yml "$REPO_SITE"
check_alone .github/workflows/release.yml "$APP_SITE"
check_alone .github/workflows/appstore.yml "$APP_ONLY"

base="$(git rev-parse HEAD)"
printf 'ci\n' > .github/workflows/ci.yml
commit
check 'ci.yml runs full build plus Sequoia' 0 "$APP_SEQUOIA" --event pull_request --base "$base"

for path in scripts/sparkle-version.env scripts/fetch-sparkle.sh; do
    base="$(git rev-parse HEAD)"
    printf 'pin\n' > "$path"
    commit
    check "$path runs the app suite" 0 "$APP_ONLY" --event pull_request --base "$base"
done

base="$(git rev-parse HEAD)"
mkdir -p UITests
printf 'ui\n' > UITests/VitrineUITests.swift
commit
check 'UI tests only' 0 "$UI_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'ui\n' > UITests/OtherUITests.swift
printf 'repo\n' > RepositoryTests/OtherTests.swift
commit
check 'mixed UI and repo tests fall back to full app' 0 "$APP_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'changed nested Markdown\n' > Vitrine/Resources/README.md
commit
check 'nested Markdown' 0 "$APP_ONLY" --event pull_request --base "$base"
check 'empty diff' 0 "$FULL" --event pull_request --base HEAD

base="$(git rev-parse HEAD)"
git mv Vitrine/App.swift docs/App.swift
commit
check 'rename into docs still runs app gates' 0 "$APP_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
rm Vitrine/Resources/README.md
commit
check 'deleted application file' 0 "$APP_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'spaces\n' > 'docs/with spaces.md'
printf 'spaces\n' > 'Release Notes.md'
commit
check 'spaces in document paths' 0 "$DOCS_ONLY" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'Unicode\n' > 'docs/café.md'
commit
check 'Git-quoted Unicode stays conservative' 0 "$FULL" --event pull_request --base "$base"
git config core.quotePath false
check 'unquoted Unicode follows its prefix' 0 "$DOCS_ONLY" --event pull_request --base "$base"
git config core.quotePath true

base="$(git rev-parse HEAD)"
printf 'newline\n' > $'docs/line\nbreak.md'
commit
check 'Git-quoted newline stays conservative' 0 "$FULL" --event pull_request --base "$base"

base="$(git rev-parse HEAD)"
printf 'literal\n' > "docs/\$(touch canary).md"
commit
check 'shell metacharacters are literal paths' 0 "$DOCS_ONLY" --event pull_request --base "$base"
[ ! -e canary ] || { printf 'FAIL: evaluated a path\n' >&2; exit 1; }

check 'missing base runs gates' 0 "$FULL" --event pull_request
check 'empty base runs gates' 0 "$FULL" --event=pull_request --base=
check 'equals options' 0 "$DOCS_ONLY" --event=pull_request --base="$base"
check 'invalid Git revision' 1 '' --event pull_request --base no-such-revision
check 'non-PR still reports an invalid base' 1 '' --event push --base no-such-revision
check 'missing event' 2 ''
check 'empty event' 2 '' --event=
check 'missing event value' 2 '' --event
check 'missing base value' 2 '' --event pull_request --base
check 'option is not an event value' 2 '' --event --base HEAD
check 'unknown option' 2 '' --unknown
check 'unexpected positional argument' 2 '' --event pull_request extra

printf 'CI change classification passed (%s cases).\n' "$cases"
