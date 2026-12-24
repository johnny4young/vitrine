#!/usr/bin/env bash
# Opt-in installer for a fast pre-push hook that runs `make lint-swift` (~9 s).
set -euo pipefail

usage() {
    printf 'usage: install-git-hooks.sh [--uninstall]\n'
}

uninstall=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --uninstall) uninstall=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

hooks_dir="$(git rev-parse --git-path hooks)"
hook_path="${hooks_dir}/pre-push"
marker="# vitrine-managed-pre-push-hook"

if "$uninstall"; then
    if [ -f "$hook_path" ] && grep -Fq "$marker" "$hook_path"; then
        rm -f "$hook_path"
        echo "Removed Vitrine pre-push hook at ${hook_path}."
    else
        echo "No Vitrine-managed pre-push hook found at ${hook_path}."
    fi
    exit 0
fi

if [ -f "$hook_path" ] && ! grep -Fq "$marker" "$hook_path"; then
    echo "error: ${hook_path} already exists and is not managed by Vitrine; refuse to overwrite." >&2
    exit 1
fi

mkdir -p "$hooks_dir"
cat > "$hook_path" <<'EOF'
#!/usr/bin/env bash
# vitrine-managed-pre-push-hook
set -euo pipefail
make lint-swift
EOF
chmod +x "$hook_path"
echo "Installed Vitrine pre-push hook at ${hook_path} (runs 'make lint-swift')."
