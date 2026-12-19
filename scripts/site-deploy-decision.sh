#!/usr/bin/env bash
# Decide whether the website may deploy to production; never deploys anything itself.
# stdout is a GitHub Actions output (published=true|false); diagnostics belong on stderr.
set -euo pipefail

usage() {
    printf 'usage: site-deploy-decision.sh --project PATH [--repository OWNER/REPO]\n       site-deploy-decision.sh --self-test\n'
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
repository="${GITHUB_REPOSITORY:-}"
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --project|--repository)
            [ "$#" -ge 2 ] && [[ "$2" != -* ]] || argument_error
            if [ "$1" = --project ]; then project="$2"; else repository="$2"; fi
            shift 2
            ;;
        --project=*) project="${1#*=}"; shift ;;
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

# The site's version, release highlights and RSS feed all follow project.yml, so production
# follows main except while a version bump waits for its release to become public.
version="$("$(dirname "${BASH_SOURCE[0]}")/project-version.sh" --project "$project")"
tag="v${version}"
published_tag="$(api "repos/${repository}/releases/tags/${tag}" \
    --jq 'select(.draft == false and .prerelease == false) | .tag_name')"
[ "$published_tag" = "$tag" ] \
    || validate_only "${tag} is not a published stable release yet; the release deploys the site."

# A re-run or queued run for an older commit must not roll production back.
head_commit="$(git rev-parse HEAD)"
main_line="$(git ls-remote --exit-code origin refs/heads/main)" \
    || fail "Could not read main from origin to confirm ${head_commit} is its tip."
main_commit="${main_line%%[[:space:]]*}"
[ "$main_commit" = "$head_commit" ] \
    || validate_only "main has moved to ${main_commit:0:12}; the run for that commit owns production."

summarize "### Production deploys from main at ${head_commit:0:12}" "" "${tag} is published."
printf 'published=true\n'
