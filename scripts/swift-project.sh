#!/bin/bash
set -euo pipefail

developer_dir=${DEVELOPER_DIR:-$(xcode-select -p)}
sdk_path=${PLUGIN_SHELF_SDK:-$(xcrun --sdk macosx --show-sdk-path)}
sdk_version=$(xcrun --sdk "$sdk_path" --show-sdk-version)
clt_only=false
if [[ "$developer_dir" == */CommandLineTools ]]; then
    clt_only=true
    # SwiftUI's SDK 27 State macro needs the plugin that ships with full Xcode.
    if (( ${sdk_version%%.*} >= 27 )); then
        if [[ -n "${PLUGIN_SHELF_SDK:-}" || ! -d "$developer_dir/SDKs/MacOSX26.sdk" ]]; then
            printf '%s\n' 'SDK 27 requires full Xcode. Select it with DEVELOPER_DIR or set PLUGIN_SHELF_SDK to an installed older macOS SDK path.' >&2
            exit 1
        fi
        sdk_path="$developer_dir/SDKs/MacOSX26.sdk"
        sdk_version=$(xcrun --sdk "$sdk_path" --show-sdk-version)
    fi
fi

command=${1:?Use build, test, sdk-path or sdk-version.}
shift
case "$command" in
    sdk-path) printf '%s\n' "$sdk_path"; exit ;;
    sdk-version) printf '%s\n' "$sdk_version"; exit ;;
    build|test) ;;
    *) printf 'Unknown Swift project command: %s\n' "$command" >&2; exit 2 ;;
esac

flags=(--sdk "$sdk_path" --build-system native)
if $clt_only; then
    tests="$developer_dir/Library/Developer"
    if [[ "$command" == test && -d "$tests/Frameworks/Testing.framework" ]]; then
        flags+=(-Xswiftc -F -Xswiftc "$tests/Frameworks" -Xswiftc -L -Xswiftc "$tests/usr/lib"
            -Xswiftc -plugin-path -Xswiftc "$developer_dir/usr/lib/swift/host/plugins/testing"
            -Xlinker -rpath -Xlinker "$tests/Frameworks" -Xlinker -rpath -Xlinker "$tests/usr/lib")
    fi
fi
if (( ${sdk_version%%.*} >= 27 )); then
    flags+=(-Xswiftc -D -Xswiftc SHELF_MACOS27_SDK)
fi
export SDKROOT="$sdk_path"
exec swift "$command" "${flags[@]}" "$@"
