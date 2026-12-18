#!/usr/bin/env bash
# Decide whether the website may deploy to production; never deploys anything itself.
# stdout is a GitHub Actions output (published=true|false); diagnostics belong on stderr.
set -euo pipefail

usage() {
    printf 'usage: site-deploy-decision.sh --project PATH [--release-ref TAG] [--event NAME] [--ref REF] [--repository OWNER/REPO]\n       site-deploy-decision.sh --self-test\n'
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
event="${GITHUB_EVENT_NAME:-}"
ref="${GITHUB_REF:-}"
repository="${GITHUB_REPOSITORY:-}"
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --project|--release-ref|--event|--ref|--repository)
            [ "$#" -ge 2 ] && [[ "$2" != -* ]] || argument_error
            case "$1" in
                --project) project="$2" ;;
                --release-ref) release_ref="$2" ;;
                --event) event="$2" ;;
                --ref) ref="$2" ;;
                *) repository="$2" ;;
            esac
            shift 2
            ;;
        --project=*) project="${1#*=}"; shift ;;
        --release-ref=*) release_ref="${1#*=}"; shift ;;
        --event=*) event="${1#*=}"; shift ;;
        --ref=*) ref="${1#*=}"; shift ;;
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

validate_only() {
    summarize "### Source validated; production unchanged" "" "$@"
    printf 'published=false\n'
    exit 0
}

api_errors="$(mktemp "${TMPDIR:-/tmp}/vitrine-site-deploy-api.XXXXXX")"
trap 'rm -f "$api_errors"' EXIT

# A 404 is an answer (nothing matches); any other failure must not read as one.
api() {
    local output
    if output="$(gh api "$@" 2> "$api_errors")"; then
        printf '%s\n' "$output"
    elif ! grep -qF '(HTTP 404)' "$api_errors"; then
        fail "GitHub API request for $1 failed: $(tail -n 1 "$api_errors")"
    fi
}

# The one owner of "latest published stable tag": the tag of project.yml's version,
# confirmed by a non-draft, non-prerelease GitHub Release.
version="$("$(dirname "${BASH_SOURCE[0]}")/project-version.sh" --project "$project")"
tag="v${version}"
published_tag="$(api "repos/${repository}/releases/tags/${tag}" \
    --jq 'select(.draft == false and .prerelease == false) | .tag_name')"

require_annotated_tag() {
    [ "$(git cat-file -t "refs/tags/${tag}" 2>/dev/null || true)" = tag ] \
        || fail "Website deployment requires the annotated tag ${tag}."
    git rev-list -n 1 "refs/tags/${tag}"
}

head_commit="$(git rev-parse HEAD)"

if [ -n "$release_ref" ]; then
    [ "$release_ref" = "$tag" ] \
        || fail "Requested website ref ${release_ref} does not match MARKETING_VERSION ${tag}."
    tag_commit="$(require_annotated_tag)"
    [ "$head_commit" = "$tag_commit" ] \
        || fail "Checked-out website commit ${head_commit} does not match ${tag} at ${tag_commit}."
    [ "$published_tag" = "$tag" ] \
        || fail "Website tag ${tag} has no matching published stable GitHub Release."
    summarize "### Production deploys from release tag ${tag}" ""
    printf 'published=true\n'
    exit 0
fi

# Main may carry website copy for unreleased app features, so a push deploys only while
# every file that ships in the app or CLI is identical to the newest finished release.
[ "$event" = push ] && [ "$ref" = refs/heads/main ] \
    || fail "Without a release tag, production deploys only from a push to main (got ${event} ${ref})."
[ "$published_tag" = "$tag" ] \
    || validate_only "There is no published stable release ${tag} yet, so main may describe unreleased work."
latest_tag="$(api "repos/${repository}/releases/latest" --jq '.tag_name')"
[ "$latest_tag" = "$tag" ] \
    || validate_only "The latest published stable release is ${latest_tag:-unknown}, not ${tag}."
[ "$(git rev-parse --is-shallow-repository)" = false ] \
    || fail "The checkout is shallow, so the diff against ${tag} cannot be trusted."
tag_commit="$(require_annotated_tag)"
# The release is public before its QA, distribution and own site deploy finish.
release_run="$(api "repos/${repository}/actions/workflows/release.yml/runs?event=push&branch=${tag}&status=success" \
    --jq ".workflow_runs[] | select(.head_sha == \"${tag_commit}\") | .id")"
[ -n "$release_run" ] \
    || validate_only "The release workflow for ${tag} has not finished successfully, so its own deploy owns production."
# A re-run or queued run for an older commit must not roll production back.
main_line="$(git ls-remote --exit-code origin refs/heads/main)" \
    || fail "Could not read main from origin to confirm ${head_commit} is its tip."
main_commit="${main_line%%[[:space:]]*}"
[ "$main_commit" = "$head_commit" ] \
    || validate_only "main has moved to ${main_commit:0:12}; the run for that commit owns production."
# List both sides of a rename, so moving app source into an allowed path still blocks.
changed="$(git diff --name-only --no-renames "refs/tags/${tag}" HEAD)" \
    || fail "Could not diff ${tag} against ${head_commit}."

blocking=()
count=0
while IFS= read -r path; do
    [ -n "$path" ] || continue
    count=$((count + 1))
    case "$path" in
        # Build inputs and dependency pins ship in the next build despite living in tooling.
        scripts/*.env|scripts/build-dmg.sh|scripts/fetch-*|.github/actions/*) blocking+=("$path") ;;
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
    validate_only \
        "${#blocking[@]} app path(s) changed since ${tag}; production waits for the next release:" \
        "" "${listed[@]}"
fi
summarize "### Production deploys from main at ${head_commit:0:12}" "" \
    "The app is unchanged since ${tag}: only non-app paths changed since ${tag} (${count} file(s))."
printf 'published=true\n'
