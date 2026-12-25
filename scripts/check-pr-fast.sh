#!/usr/bin/env bash
# Select (and optionally run) the smallest local Make test target covering the current diff.
# Fails closed to `test` (full Vitrine scheme) on empty diffs, missing bases, or mixed scopes.
set -euo pipefail

usage() {
    printf 'usage: check-pr-fast.sh [--base REV] [--run]\n       check-pr-fast.sh --self-test\n'
}

base=""
run_selected=false
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --base)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            base="$2"
            shift 2
            ;;
        --run) run_selected=true; shift ;;
        --self-test) self_test=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

select_lane() {
    local changed="$1"
    local count=0
    local all_non_code=true
    local all_repo=true
    local all_domain=true
    local all_rendering=true
    local all_ui=true
    local has_site=false

    while IFS= read -r path; do
        [ -n "$path" ] || continue
        count=$((count + 1))

        case "$path" in
            site/*) has_site=true ;;
        esac

        case "$path" in
            docs/*|site/*|.design-sync/*|.github/ISSUE_TEMPLATE/*|\
            .claude/*|.agents/*|.codex/*|\
            .github/dependabot.yml|.github/CODEOWNERS|.github/FUNDING.yml|\
            .github/centinela.json|.github/workflows/centinela*.yml|\
            .github/workflows/deploy-site.yml|.github/workflows/dependency-freshness.yml|\
            ruff.toml|LICENSE)
                continue
                ;;
        esac
        if [[ "$path" != */* && "$path" == *.md ]]; then
            continue
        fi

        # Version pins and framework fetch scripts change what the app is built from.
        case "$path" in
            scripts/fetch-*.sh|scripts/*-version.env) all_repo=false ;;
        esac

        all_non_code=false
        case "$path" in
            RepositoryTests/*|.github/workflows/*|.github/actions/*|scripts/*|\
            Tests/ProjectVersionSupport.swift|Tests/RepositorySubpath.swift)
                ;;
            *) all_repo=false ;;
        esac
        case "$path" in
            VitrineDomain/*|DomainTests/*) ;;
            *) all_domain=false ;;
        esac
        case "$path" in
            VitrineRendering/*|RenderingTests/*) ;;
            *) all_rendering=false ;;
        esac
        case "$path" in
            UITests/*) ;;
            *) all_ui=false ;;
        esac
    done <<< "$changed"

    if [ "$count" -eq 0 ]; then
        printf 'test\n'
        return 0
    fi
    if "$all_non_code"; then
        if "$has_site"; then
            printf 'site-test\n'
        else
            printf 'none\n'
        fi
        return 0
    fi
    if "$all_repo"; then
        printf 'test-repository\n'
    elif "$all_domain"; then
        printf 'test-domain\n'
    elif "$all_rendering"; then
        printf 'test-rendering\n'
    elif "$all_ui"; then
        printf 'build-ui-tests\n'
    else
        printf 'test\n'
    fi
}

if "$self_test"; then
    assert_lane() {
        local label="$1" expected="$2" input="$3"
        local actual
        actual="$(select_lane "$input")"
        if [ "$actual" != "$expected" ]; then
            printf 'FAIL: %s (got %s, expected %s)\n' "$label" "$actual" "$expected" >&2
            exit 1
        fi
    }
    assert_lane 'empty diff fails closed' 'test' ''
    assert_lane 'docs only' 'none' $'docs/RELEASING.md\nREADME.md'
    assert_lane 'site only' 'site-test' $'site/src/pages/index.astro\ndocs/HELP.md'
    assert_lane 'repository contracts' 'test-repository' $'RepositoryTests/WorkflowConfigurationTests.swift\nscripts/check-perf.py'
    assert_lane 'domain only' 'test-domain' $'VitrineDomain/Foo.swift\nDomainTests/FooTests.swift'
    assert_lane 'rendering only' 'test-rendering' $'VitrineRendering/Bar.swift\nRenderingTests/BarTests.swift'
    assert_lane 'ui tests only' 'build-ui-tests' 'UITests/VitrineUITests.swift'
    assert_lane 'mixed domain and app' 'test' $'VitrineDomain/Foo.swift\nVitrine/App/AppDelegate.swift'
    assert_lane 'project.yml fails closed' 'test' 'project.yml'
    assert_lane 'version pin' 'test' 'scripts/sparkle-version.env'
    assert_lane 'fetch script' 'test' 'scripts/fetch-sparkle.sh'
    printf 'check-pr-fast self-test passed (11 cases).\n'
    exit 0
fi

if [ -z "$base" ]; then
    if git rev-parse --verify origin/main >/dev/null 2>&1; then
        base="origin/main"
    elif git rev-parse --verify main >/dev/null 2>&1; then
        base="main"
    fi
fi

changed=""
if [ -n "$base" ]; then
    # Include both committed branch changes and local working-tree modifications.
    committed="$(git diff --name-only --no-renames "${base}...HEAD" 2>/dev/null || true)"
    unstaged="$(git diff --name-only --no-renames 2>/dev/null || true)"
    staged="$(git diff --cached --name-only --no-renames 2>/dev/null || true)"
    changed="$(printf '%s\n%s\n%s\n' "$committed" "$unstaged" "$staged" | sort -u)"
fi

lane="$(select_lane "$changed")"
printf 'check-pr-fast selected: %s\n' "$lane" >&2

if ! "$run_selected"; then
    printf '%s\n' "$lane"
    exit 0
fi

case "$lane" in
    none)
        echo "Docs/tooling-only diff: lint already qualified this change."
        ;;
    site-test)
        make site-test
        ;;
    test-repository)
        make test-repository
        ;;
    test-domain)
        make test SCHEME=VitrineDomain
        ;;
    test-rendering)
        make test SCHEME=VitrineRendering
        ;;
    build-ui-tests)
        make build-ui-tests
        ;;
    test)
        make test
        ;;
esac
