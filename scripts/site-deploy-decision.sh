#!/usr/bin/env bash
# Decide whether the website may deploy to production; never deploys anything itself.
# stdout is a GitHub Actions output (published=true|false); diagnostics belong on stderr.
set -euo pipefail

usage() {
    printf 'usage: site-deploy-decision.sh --project PATH [--release-ref TAG] [--repository OWNER/REPO]\n       site-deploy-decision.sh --self-test\n'
}

argument_error() {
    usage >&2
    exit 2
}

fail() {
    printf '::error::%s\n' "$1" >&2
    exit 1
}

project=""
release_ref=""
repository="${GITHUB_REPOSITORY:-}"
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --project|--release-ref|--repository)
            [ "$#" -ge 2 ] && [[ "$2" != -* ]] || argument_error
            case "$1" in
                --project) project="$2" ;;
                --release-ref) release_ref="$2" ;;
                *) repository="$2" ;;
            esac
            shift 2
            ;;
        --project=*) project="${1#*=}"; shift ;;
        --release-ref=*) release_ref="${1#*=}"; shift ;;
        --repository=*) repository="${1#*=}"; shift ;;
        --self-test) self_test=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) argument_error ;;
    esac
done

if "$self_test"; then
    exec "$BASH" "$(dirname "${BASH_SOURCE[0]}")/test-site-deploy-decision.sh"
fi
[ -n "$project" ] && [ -n "$repository" ] || argument_error

summarize() {
    printf '%s\n' "$@" >&2
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then printf '%s\n' "$@" >> "$GITHUB_STEP_SUMMARY"; fi
}

# The one owner of "latest published stable tag": the tag of project.yml's version,
# confirmed by a non-draft, non-prerelease GitHub Release.
version="$("$(dirname "${BASH_SOURCE[0]}")/project-version.sh" --project "$project")"
tag="v${version}"
published_tag="$(gh api "repos/${repository}/releases/tags/${tag}" \
    --jq 'select(.draft == false and .prerelease == false) | .tag_name' 2>/dev/null || true)"

require_annotated_tag() {
    [ "$(git cat-file -t "refs/tags/${tag}" 2>/dev/null || true)" = tag ] \
        || fail "Website deployment requires the annotated tag ${tag}."
}

head_commit="$(git rev-parse HEAD)"

if [ -n "$release_ref" ]; then
    [ "$release_ref" = "$tag" ] \
        || fail "Requested website ref ${release_ref} does not match MARKETING_VERSION ${tag}."
    require_annotated_tag
    tag_commit="$(git rev-list -n 1 "refs/tags/${tag}")"
    [ "$head_commit" = "$tag_commit" ] \
        || fail "Checked-out website commit ${head_commit} does not match ${tag} at ${tag_commit}."
    [ "$published_tag" = "$tag" ] \
        || fail "Website tag ${tag} has no matching published stable GitHub Release."
    summarize "### Production deploys from release tag ${tag}" ""
    printf 'published=true\n'
    exit 0
fi

# Main may carry website copy for unreleased app features, so a push deploys only while
# every file that ships in the app or CLI is identical to the published release.
if [ "$published_tag" != "$tag" ]; then
    summarize "### Source validated; production unchanged" "" \
        "There is no published stable release ${tag} yet, so main may describe unreleased work."
    printf 'published=false\n'
    exit 0
fi
[ "$(git rev-parse --is-shallow-repository)" = false ] \
    || fail "The checkout is shallow, so the diff against ${tag} cannot be trusted."
require_annotated_tag
# List both sides of a rename, so moving app source into an allowed path still blocks.
changed="$(git diff --name-only --no-renames "refs/tags/${tag}" HEAD)" \
    || fail "Could not diff ${tag} against ${head_commit}."

blocking=()
count=0
while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))
    case "$path" in
        # Dependency pins ship in the next build even though they live beside tooling.
        scripts/*.env) blocking+=("$path") ;;
        site/*|docs/*|.github/*|.claude/*|.design-sync/*|qa/*|scripts/*) ;;
        Tests/*|DomainTests/*|RenderingTests/*|RepositoryTests/*|UITests/*) ;;
        Makefile|LICENSE|.gitignore|.swift-format|ruff.toml) ;;
        CHANGELOG.md) blocking+=("$path") ;;
        *)
            if [[ "$path" != */* && "$path" == *.md ]]; then continue; fi
            blocking+=("$path")
            ;;
    esac
done <<< "$changed"

if [ "${#blocking[@]}" -gt 0 ]; then
    listed=()
    for path in "${blocking[@]:0:10}"; do listed+=("- \`${path}\`"); done
    summarize "### Source validated; production unchanged" "" \
        "${#blocking[@]} app path(s) changed since ${tag}; production waits for the next release:" \
        "" "${listed[@]}"
    printf 'published=false\n'
    exit 0
fi
summarize "### Production deploys from main at ${head_commit:0:12}" "" \
    "The app is unchanged since ${tag}: only non-app paths changed since ${tag} (${count} file(s))."
printf 'published=true\n'
