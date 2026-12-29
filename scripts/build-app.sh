#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
sdk_path="$(scripts/swift-project.sh sdk-path)"
sdk_version="$(xcrun --sdk "$sdk_path" --show-sdk-version)"
scratch_path=".build/packaging-sdk-$sdk_version"
export PLUGIN_SHELF_SDK="$sdk_path"
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
app_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' Resources/Info.plist)
[[ "$app_name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { printf 'Invalid app name: %s\n' "$app_name" >&2; exit 1; }
bundle="$build_dir/$app_name.app"
output="${DIST_DIR:-dist}"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$output"
read -r -a architectures <<< "${BUILD_ARCHS:-arm64 x86_64}"
archive="$app_name-universal.zip"
versioned_archive=""
if [[ "${#architectures[@]}" -eq 1 ]]; then
    archive="$app_name-${architectures[0]}.zip"
else
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { printf 'Invalid app version: %s\n' "$version" >&2; exit 1; }
    versioned_archive="$app_name-$version-universal.zip"
fi
# Keep test builds and toolchains without SwiftPM link-time optimization on the normal path.
lto=false
if [[ "$(swift build --help-hidden 2>/dev/null)" == *--experimental-lto-mode* ]]; then
    lto=true
fi
bins=()
for arch in "${architectures[@]}"; do
    triple="$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET"
    # The app has no loadable clients. Allow dead stripping across its static modules.
    # Keep the SDK used for linking distinct from the deployment target.
    build_flags=(--scratch-path "$scratch_path" --triple "$triple"
        -Xswiftc -Osize -Xlinker -no_exported_symbols
        -Xlinker -platform_version -Xlinker macos -Xlinker "$MACOSX_DEPLOYMENT_TARGET" -Xlinker "$sdk_version")
    if $lto; then
        build_flags+=(--experimental-lto-mode full -Xswiftc -gnone)
    fi
    scripts/swift-project.sh build -c release "${build_flags[@]}" --product PluginShelf
    bin_dir=$(scripts/swift-project.sh build -c release "${build_flags[@]}" --show-bin-path)
    bins+=("$bin_dir/PluginShelf")
done
lipo -create "${bins[@]}" -output "$bundle/Contents/MacOS/PluginShelf"
# Ship the release executable without debugger symbols or its local symbol table.
xcrun strip -x -S "$bundle/Contents/MacOS/PluginShelf"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp Resources/InstallerShelf-LICENSE.txt "$bundle/Contents/Resources/InstallerShelf-LICENSE.txt"
cp Resources/PluginShelf.icns "$bundle/Contents/Resources/PluginShelf.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --entitlements Resources/Automation.entitlements "$bundle"
codesign --verify --strict --all-architectures "$bundle"
ditto -c -k --keepParent --norsrc --zlibCompressionLevel 9 "$bundle" "$build_dir/$archive"
# Stage the public ZIP under its versioned name and keep the existing CI name.
if [[ -n "$versioned_archive" ]]; then
    cp "$build_dir/$archive" "$build_dir/$versioned_archive"
fi
ditto "$bundle" "$output/$app_name.app"
if [[ -n "$versioned_archive" ]]; then
    mv -f "$build_dir/$versioned_archive" "$output/$versioned_archive"
    shasum -a 256 "$output/$versioned_archive"
fi
mv -f "$build_dir/$archive" "$output/$archive"
codesign --verify --strict --all-architectures "$output/$app_name.app"
shasum -a 256 "$output/$archive"
