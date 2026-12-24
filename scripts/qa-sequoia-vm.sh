#!/usr/bin/env bash
# Smoke-test the host-built Vitrine.app (and embedded vitrine-cli) inside an ephemeral,
# isolated VMPal macOS 15 Sequoia clone. Requires zero Xcode inside the VM and persists
# 0 GB on the host SSD (APFS CoW clone is deleted automatically on exit).
set -euo pipefail

usage() {
    printf 'usage: qa-sequoia-vm.sh [--vm NAME] [--app PATH] [--skip-build]\n'
}

vm_name="${VITRINE_SEQUOIA_VM:-macos15-sequoia}"
app_path=""
skip_build=false

while [ "$#" -gt 0 ]; do
    case "$1" in
        --vm)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            vm_name="$2"
            shift 2
            ;;
        --app)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            app_path="$2"
            shift 2
            ;;
        --skip-build) skip_build=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

vmpal_cmd=()
if [ -n "${VMPAL_BIN:-}" ] && [ -x "${VMPAL_BIN}" ]; then
    vmpal_cmd=("${VMPAL_BIN}")
elif command -v vmpal >/dev/null 2>&1; then
    vmpal_cmd=("$(command -v vmpal)")
elif [ -x "/Applications/VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine" ]; then
    vmpal_cmd=("/Applications/VMPal.app/Contents/Helpers/VMPalMachine.app/Contents/MacOS/VMPalMachine" "--cli")
else
    echo "error: VMPal CLI not found; install VMPal or set VMPAL_BIN." >&2
    exit 1
fi

vm_list="$("${vmpal_cmd[@]}" list)"
if ! grep -Fq "${vm_name}" <<< "$vm_list"; then
    echo "error: VMPal VM '${vm_name}' not found; create it or pass --vm NAME." >&2
    exit 1
fi

if [ -z "$app_path" ]; then
    if ! "$skip_build"; then
        make build
    fi
    developer_dir="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
    shared_dd="${SHARED_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/Vitrine-shared}"
    derived_flag=()
    if [ -n "$shared_dd" ]; then
        derived_flag=(-derivedDataPath "$shared_dd")
    fi
    products_dir="$(
        env DEVELOPER_DIR="$developer_dir" xcodebuild \
            -project Vitrine.xcodeproj -scheme Vitrine -configuration Debug \
            "${derived_flag[@]}" -showBuildSettings \
            | awk '/^[[:space:]]*BUILT_PRODUCTS_DIR = / { print $3; exit }'
    )"
    app_path="${products_dir}/Vitrine.app"
fi

if [ ! -d "$app_path" ] || [ ! -x "${app_path}/Contents/MacOS/vitrine-cli" ]; then
    echo "error: built Vitrine.app (with embedded vitrine-cli) not found at '${app_path}'." >&2
    exit 1
fi

echo "==> Running isolated macOS 15 runtime smoke in VMPal VM '${vm_name}' using ${app_path}"
"${vmpal_cmd[@]}" run "${vm_name}" \
    --in-background \
    --isolated \
    --copy-in "${app_path}:/tmp/Vitrine.app" \
    -- bash -euo pipefail -c '
        sw_vers
        cli="/tmp/Vitrine.app/Contents/MacOS/vitrine-cli"
        "$cli" --version
        printf "let greeting = \"Hello from Sequoia\"\n" | "$cli" --lang swift --output /tmp/sequoia-smoke.png
        test -s /tmp/sequoia-smoke.png
        file_info="$(file /tmp/sequoia-smoke.png)"
        grep -Fq "PNG image data" <<< "$file_info"
        echo "✓ Vitrine CLI rendered a valid PNG on $(sw_vers -productName) $(sw_vers -productVersion)."
    '
