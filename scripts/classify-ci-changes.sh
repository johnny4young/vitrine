#!/usr/bin/env bash
# Classify a pull request without Python.
# stdout is GitHub Actions key=value outputs; diagnostics belong on stderr.
set -euo pipefail

usage() {
    printf 'usage: classify-ci-changes.sh --event EVENT [--base REV]\n       classify-ci-changes.sh --self-test\n'
}

argument_error() {
    usage >&2
    exit 2
}

event=""
base=""
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --event|--base)
            [ "$#" -ge 2 ] && [[ "$2" != -* ]] || argument_error
            if [ "$1" = --event ]; then event="$2"; else base="$2"; fi
            shift 2
            ;;
        --event=*) event="${1#*=}"; shift ;;
        --base=*) base="${1#*=}"; shift ;;
        --self-test) self_test=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) argument_error ;;
    esac
done

if "$self_test"; then
    exec "$BASH" "$(dirname "${BASH_SOURCE[0]}")/test-ci-changes.sh"
fi
[ -n "$event" ] || argument_error

changed=""
if [ -n "$base" ]; then
    # List both sides of a rename, so moving application code into docs still runs gates.
    # Check the command's status before reading: a process substitution would hide failure.
    changed="$(git diff --name-only --no-renames "${base}...HEAD")" || exit 1
fi

is_non_app() {
    case "$1" in
        docs/*|site/*|.design-sync/*|.github/ISSUE_TEMPLATE/*|\
        .claude/*|.agents/*|.codex/*|\
        .github/CODEOWNERS|.github/FUNDING.yml|.github/PULL_REQUEST_TEMPLATE.md|\
        .github/centinela.json|LICENSE)
            return 0
            ;;
    esac
    [[ "$1" != */* && "$1" == *.md ]]
}

is_repo_contract() {
    case "$1" in
        # Version pins and framework fetch scripts change what the app is built from.
        scripts/fetch-*.sh|scripts/*-version.env) return 1 ;;
        .github/workflows/ci.yml|.github/actions/setup-macos-toolchain/*)
            return 1
            ;;
        # The app suite, not RepositoryTests, holds some of these two workflows' guards.
        .github/workflows/release.yml|.github/workflows/appstore.yml)
            return 1
            ;;
        RepositoryTests/*|.github/workflows/*|.github/actions/*|scripts/*|\
        .github/dependabot.yml|ruff.toml|\
        Tests/ProjectVersionSupport.swift|Tests/RepositorySubpath.swift)
            return 0
            ;;
    esac
    return 1
}

is_sequoia_surface() {
    case "$1" in
        \"*|\
        project.yml|Makefile|\
        .github/workflows/ci.yml|.github/actions/setup-macos-toolchain/*|\
        Vitrine/Editor/AlternativeTextModelDrafter.swift|\
        Vitrine/MenuBar/MenuBarCaptureSummary.swift|\
        Vitrine/MenuBar/MenuBarPanelState.swift|\
        Vitrine/MenuBar/ClipboardMonitor.swift|\
        Tests/MenuBarCaptureSummaryTests.swift|\
        Tests/EditorStateHintsTests.swift|\
        Tests/AlternativeTextDraftTests.swift)
            return 0
            ;;
    esac
    return 1
}

count=0
all_non_app=true
all_repo_contract=true
all_ui_tests=true
has_site=false
has_sequoia=false

while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))

    case "$path" in
        # The site tests also assert these two workflows' checkout wiring.
        site/*|\"*|.github/workflows/deploy-site.yml|.github/workflows/release.yml)
            has_site=true
            ;;
    esac

    if is_sequoia_surface "$path"; then
        has_sequoia=true
    fi

    if is_non_app "$path"; then
        continue
    fi

    all_non_app=false
    if ! is_repo_contract "$path"; then
        all_repo_contract=false
    fi
    case "$path" in
        UITests/*) ;;
        *) all_ui_tests=false ;;
    esac
done <<< "$changed"

app=true
site=true
repo_tests_only=false
ui_tests_only=false
sequoia=true

if [ "$event" = pull_request ] && [ "$count" -gt 0 ]; then
    site="$has_site"
    if "$all_non_app"; then
        app=false
        sequoia=false
    else
        sequoia="$has_sequoia"
        if "$all_repo_contract"; then
            repo_tests_only=true
        elif "$all_ui_tests"; then
            ui_tests_only=true
        fi
    fi
fi

printf '%s changed file(s); app=%s site=%s repo_tests_only=%s ui_tests_only=%s sequoia=%s.\n' \
    "$count" "$app" "$site" "$repo_tests_only" "$ui_tests_only" "$sequoia" >&2
printf 'app=%s\n' "$app"
printf 'site=%s\n' "$site"
printf 'repo_tests_only=%s\n' "$repo_tests_only"
printf 'ui_tests_only=%s\n' "$ui_tests_only"
printf 'sequoia=%s\n' "$sequoia"
