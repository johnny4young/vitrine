#!/usr/bin/env bash
# Decide what the website deploy may publish; never deploys anything itself.
# stdout is one GitHub Actions line: deploy=true|false, or SITE_RELEASED_VERSION=X.Y.Z with
# --released-version. The deploy decision reads SITE_RELEASED_VERSION. Diagnostics go to stderr.
set -euo pipefail

usage() {
    printf 'usage: site-deploy-decision.sh [--released-version] [--repository OWNER/REPO]\n       site-deploy-decision.sh --self-test\n'
}

argument_error() {
    usage >&2
    exit 2
}

fail() {
    printf '::error::%s\n' "$1" >&2
    exit 1
}

released_version=false
repository="${GITHUB_REPOSITORY:-}"
self_test=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --repository)
            [ "$#" -ge 2 ] && [[ "$2" != -* ]] || argument_error
            repository="$2"
            shift 2
            ;;
        --repository=*) repository="${1#*=}"; shift ;;
        --released-version) released_version=true; shift ;;
        --self-test) self_test=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) argument_error ;;
    esac
done

if "$self_test"; then
    exec "$BASH" "$(dirname "${BASH_SOURCE[0]}")/test-site-deploy-decision.sh"
fi

[ -n "$repository" ] || argument_error

latest_release() {
    local tag
    tag="$(gh api "repos/${repository}/releases/latest" --jq '.tag_name')" \
        || fail "Could not read the latest published release of ${repository}."
    [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] \
        || fail "The latest published release tag '${tag}' is not vX.Y.Z."
    printf '%s\n' "${tag#v}"
}

# The newest public release, not project.yml, sets the site's version, highlights and RSS.
if "$released_version"; then
    released="$(latest_release)"
    printf 'SITE_RELEASED_VERSION=%s\n' "$released"
    exit 0
fi
[ -n "${SITE_RELEASED_VERSION:-}" ] || fail "SITE_RELEASED_VERSION names the version this build shows."

summarize() {
    printf '%s\n' "$@" >&2
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then printf '%s\n' "$@" >> "$GITHUB_STEP_SUMMARY"; fi
}

# A re-run or queued run for an older commit must not roll production back.
head_commit="$(git rev-parse HEAD)"
main_line="$(git ls-remote --exit-code origin refs/heads/main)" \
    || fail "Could not read main from origin to confirm ${head_commit} is its tip."
main_commit="${main_line%%[[:space:]]*}"
if [ "$main_commit" != "$head_commit" ]; then
    summarize "### Source validated; production unchanged" "" \
        "main has moved to ${main_commit:0:12}; the run for that commit owns production."
    printf 'deploy=false\n'
    exit 0
fi
# A release published mid-run must not be overwritten by a build of the previous one.
latest="$(latest_release)"
if [ "$latest" != "$SITE_RELEASED_VERSION" ]; then
    summarize "### Source validated; production unchanged" "" \
        "Release ${latest} was published after this build of ${SITE_RELEASED_VERSION}; the release deploys it."
    printf 'deploy=false\n'
    exit 0
fi
summarize "### Production deploys from main at ${head_commit:0:12}"
printf 'deploy=true\n'
