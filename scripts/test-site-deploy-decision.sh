#!/usr/bin/env bash
# Black-box fixtures for the website deploy decision; a fake gh stands in for the API.
set -euo pipefail
decision="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/site-deploy-decision.sh"
directory="$(mktemp -d "${TMPDIR:-/tmp}/vitrine-site-deploy.XXXXXX")"
trap 'rm -rf "$directory"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GITHUB_REPOSITORY=owner/repo
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT

# The fake answers only for the tag named in FAKE_PUBLISHED, like a published stable release.
mkdir "$directory/bin" "$directory/hooks"
cat > "$directory/bin/gh" <<'FAKE'
#!/usr/bin/env bash
[ "$1" = api ] && [ -n "${FAKE_PUBLISHED:-}" ] \
    && [ "$2" = "repos/owner/repo/releases/tags/${FAKE_PUBLISHED}" ] || exit 1
printf '%s\n' "$FAKE_PUBLISHED"
FAKE
chmod +x "$directory/bin/gh"
export PATH="$directory/bin:$PATH"

mkdir "$directory/repo"
cd "$directory/repo"
git init --quiet
git config user.name 'Site Deploy Tests'
git config user.email 'site-deploy@example.invalid'
git config commit.gpgsign false
git config tag.gpgsign false
git config core.hooksPath "$directory/hooks"
mkdir -p Vitrine site/src scripts docs
printf '    MARKETING_VERSION: "1.2.0"\n    CURRENT_PROJECT_VERSION: "7"\n' > project.yml
printf 'app\n' > Vitrine/App.swift
printf 'page\n' > site/src/index.astro
printf 'pin\n' > scripts/sparkle-version.env
printf 'log\n' > CHANGELOG.md
git add -A
git commit --quiet -m 'Release fixture'
git tag -a v1.2.0 -m 'v1.2.0'
release="$(git rev-parse HEAD)"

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

# Each scenario starts from the release commit, so earlier cases never leak into later ones.
scenario() {
    git checkout --quiet --force --detach "$release"
    git clean --quiet -fdx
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

scenario
check 'push at the release commit' 0 published=true 'Production deploys from main'

scenario
change site/src/index.astro
check 'push with website copy only' 0 published=true 'only non-app paths changed since v1.2.0'

scenario
change site/src/index.astro docs/RELEASING.md README.md AGENTS.md LICENSE .gitignore \
    .github/workflows/deploy-site.yml .claude/skills/note.md .design-sync/note.md \
    Tests/AppTests.swift RepositoryTests/RepoTests.swift UITests/UITests.swift \
    DomainTests/DomainTests.swift RenderingTests/RenderingTests.swift qa/checklist.md \
    scripts/qa-release.sh Makefile ruff.toml .swift-format
check 'push with tooling, tests and docs' 0 published=true 'Production deploys from main'

for path in Vitrine/App.swift VitrineCLI/main.swift VitrineDomain/Model.swift \
    VitrineRendering/Resources/HighlightJS/theme.css VitrineMenuBarHelper/main.swift \
    packaging/cask.rb CHANGELOG.md project.yml scripts/sparkle-version.env Package.swift \
    docs.swift; do
    scenario
    change site/src/index.astro "$path"
    check "push with app path $path" 0 published=false "$path"
done

scenario
mkdir -p docs && git mv Vitrine/App.swift docs/App.swift
git commit --quiet -m 'Move app source into docs'
check 'rename out of the app' 0 published=false 'Vitrine/App.swift'

scenario
change site/src/index.astro
FAKE_PUBLISHED='' check 'unpublished version' 0 published=false 'no published stable release v1.2.0'

scenario
change site/src/index.astro
git tag -d v1.2.0 > /dev/null
check 'published release without a local tag' 1 '' 'annotated tag v1.2.0'
git tag -a v1.2.0 -m 'v1.2.0' "$release"

scenario
change site/src/index.astro
git tag -d v1.2.0 > /dev/null
git tag v1.2.0 "$release"
check 'lightweight tag' 1 '' 'annotated tag v1.2.0'
git tag -d v1.2.0 > /dev/null
git tag -a v1.2.0 -m 'v1.2.0' "$release"

scenario
change site/src/index.astro
git branch --quiet -f shallow-source HEAD
git clone --quiet --depth 1 --branch shallow-source "file://$directory/repo" "$directory/shallow" 2> /dev/null
(cd "$directory/shallow" && git fetch --quiet --depth 1 origin 'refs/tags/v1.2.0:refs/tags/v1.2.0')
cd "$directory/shallow"
check 'shallow checkout' 1 '' 'shallow'
cd "$directory/repo"

scenario
check 'release tag' 0 published=true 'Production deploys from release tag v1.2.0' \
    --release-ref v1.2.0
check 'release tag for another version' 1 '' 'does not match MARKETING_VERSION v1.2.0' \
    --release-ref v1.1.0
FAKE_PUBLISHED='' check 'unpublished release tag' 1 '' 'no matching published stable' \
    --release-ref v1.2.0
change site/src/index.astro
check 'release tag away from its commit' 1 '' 'does not match v1.2.0' --release-ref v1.2.0

summary="$directory/summary.md"
GITHUB_STEP_SUMMARY="$summary" check 'summary file' 0 published=true 'Production deploys' \
    --release-ref=
grep -qF 'only non-app paths changed since v1.2.0' "$summary" || {
    printf 'FAIL: summary file (step summary not written)\n' >&2
    exit 1
}
cases=$((cases + 1))

status=0
"$BASH" "$decision" --project project.yml --release-ref > /dev/null 2>&1 || status=$?
[ "$status" = 2 ] || { printf 'FAIL: missing option value (exit %s)\n' "$status" >&2; exit 1; }
cases=$((cases + 1))

printf 'site-deploy-decision self-test: %s cases passed\n' "$cases"
