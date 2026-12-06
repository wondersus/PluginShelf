#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
scratch_path=".build/packaging-sdk-$sdk_version"
export SDKROOT="$sdk_path"
output="${DIST_DIR:-dist}"
mkdir -p "$output"
build_dir=$(mktemp -d "$output/.pluginshelf-build.XXXXXXXX")
bundle="$build_dir/PluginShelf.app"
app="$output/PluginShelf.app"
previous_app="$build_dir/previous.app"
app_published=0
products_published=0
cleanup() {
    local status=$?
    if (( status != 0 && ! products_published )); then
        if (( app_published )); then
            mv "$app" "$build_dir/rejected.app" || return "$status"
        fi
        if [[ -e "$previous_app" || -L "$previous_app" ]]; then
            mv "$previous_app" "$app" || return "$status"
        fi
    fi
    rm -rf "$build_dir"
}
trap cleanup EXIT
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
read -r -a architectures <<< "${BUILD_ARCHS:-arm64 x86_64}"
archive=PluginShelf-universal.zip
if [[ "${#architectures[@]}" -eq 1 ]]; then
    archive="PluginShelf-${architectures[0]}.zip"
fi
if [[ -d "$output/$archive" ]]; then
    printf 'Cannot replace archive directory %s\n' "$output/$archive" >&2
    exit 1
fi
bins=()
for arch in "${architectures[@]}"; do
    triple="$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
    # Keep the SDK used for linking distinct from the deployment target.
    build_flags=(--build-system native --scratch-path "$scratch_path" --triple "$triple" --sdk "$sdk_path"
        -Xlinker -platform_version -Xlinker macos -Xlinker "$MACOSX_DEPLOYMENT_TARGET" -Xlinker "$sdk_version")
    if (( ${sdk_version%%.*} >= 27 )); then
        build_flags+=(-Xswiftc -D -Xswiftc SHELF_MACOS27_SDK)
    fi
    swift build -c release "${build_flags[@]}" --product PluginShelf
    bin_dir=$(swift build -c release "${build_flags[@]}" --show-bin-path)
    bins+=("$bin_dir/PluginShelf")
done
lipo -create "${bins[@]}" -output "$bundle/Contents/MacOS/PluginShelf"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp Resources/InstallerShelf-LICENSE.txt "$bundle/Contents/Resources/InstallerShelf-LICENSE.txt"
cp Resources/PluginShelf.icns "$bundle/Contents/Resources/PluginShelf.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --entitlements Resources/Automation.entitlements "$bundle"
codesign --verify --strict --all-architectures "$bundle"
ditto -c -k --keepParent "$bundle" "$build_dir/$archive"
# Replace the bundle as a unit so a rebuilt App cannot inherit obsolete signed resources.
if [[ -e "$app" || -L "$app" ]]; then
    mv "$app" "$previous_app"
fi
mv "$bundle" "$app"
app_published=1
codesign --verify --strict --all-architectures "$app"
mv -f "$build_dir/$archive" "$output/$archive"
products_published=1
shasum -a 256 "$output/$archive"
