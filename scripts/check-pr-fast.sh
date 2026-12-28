#!/usr/bin/env bash
# Select (and optionally run) the smallest local Make test targets covering the current diff.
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
            # The site tests also assert these two workflows' checkout wiring.
            site/*|\"*|.github/workflows/deploy-site.yml|.github/workflows/release.yml)
                has_site=true
                ;;
        esac

        case "$path" in
            docs/*|site/*|.design-sync/*|.github/ISSUE_TEMPLATE/*|\
            .claude/*|.agents/*|.codex/*|\
            .github/CODEOWNERS|.github/FUNDING.yml|.github/PULL_REQUEST_TEMPLATE.md|\
            .github/centinela.json|LICENSE)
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
            # The app suite, not RepositoryTests, holds some of these two workflows' guards.
            .github/workflows/release.yml|.github/workflows/appstore.yml) all_repo=false ;;
            .github/dependabot.yml|ruff.toml|\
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
    local lane=test
    if "$all_repo"; then
        lane=test-repository
    elif "$all_domain"; then
        lane=test-domain
    elif "$all_rendering"; then
        lane=test-rendering
    elif "$all_ui"; then
        lane=build-ui-tests
    fi
    if "$has_site"; then
        lane="$lane site-test"
    fi
    printf '%s\n' "$lane"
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
    assert_lane 'docs only' 'none' $'docs/RELEASING.md\nREADME.md\n.github/PULL_REQUEST_TEMPLATE.md'
    assert_lane 'quoted path fails closed' 'test site-test' '"docs/caf\303\251.md"'
    assert_lane 'site only' 'site-test' $'site/src/pages/index.astro\ndocs/HELP.md'
    assert_lane 'repository contracts' 'test-repository' $'RepositoryTests/WorkflowConfigurationTests.swift\nscripts/check-perf.py'
    for path in .github/dependabot.yml ruff.toml \
        .github/workflows/{centinela,centinela-execute,dependency-freshness}.yml; do
        assert_lane "$path" 'test-repository' "$path"
    done
    assert_lane 'deploy-site.yml' 'test-repository site-test' '.github/workflows/deploy-site.yml'
    assert_lane 'release.yml' 'test site-test' '.github/workflows/release.yml'
    assert_lane 'appstore.yml' 'test' '.github/workflows/appstore.yml'
    assert_lane 'site plus app' 'test site-test' $'site/src/pages/index.astro\nVitrine/App/AppDelegate.swift'
    assert_lane 'domain only' 'test-domain' $'VitrineDomain/Foo.swift\nDomainTests/FooTests.swift'
    assert_lane 'rendering only' 'test-rendering' $'VitrineRendering/Bar.swift\nRenderingTests/BarTests.swift'
    assert_lane 'ui tests only' 'build-ui-tests' 'UITests/VitrineUITests.swift'
    assert_lane 'mixed domain and app' 'test' $'VitrineDomain/Foo.swift\nVitrine/App/AppDelegate.swift'
    assert_lane 'project.yml fails closed' 'test' 'project.yml'
    assert_lane 'version pin' 'test' 'scripts/sparkle-version.env'
    assert_lane 'fetch script' 'test' 'scripts/fetch-sparkle.sh'
    printf 'check-pr-fast self-test passed (21 cases).\n'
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

lanes="$(select_lane "$changed")"
printf 'check-pr-fast selected: %s\n' "$lanes" >&2

if ! "$run_selected"; then
    printf '%s\n' "$lanes"
    exit 0
fi

for lane in $lanes; do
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
done
