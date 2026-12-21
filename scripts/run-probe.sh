#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    choices) probe=ChoiceBenchmark ;;
    catalog) probe=LargeCatalog ;;
    *) echo "Usage: scripts/run-probe.sh choices|catalog" >&2; exit 2 ;;
esac
build="$(scripts/swift-project.sh build -c release --show-bin-path)"
objects=()
for module in RackCore InstallerShelfCore InstallerShelfWorkflow PluginShelf; do
    files=("$build/$module.build/"*.swift.o)
    [[ -f "${files[0]}" ]] || { echo "先执行 CONTRIBUTING.md 中的 Release 测试。" >&2; exit 1; }
    objects+=("${files[@]}")
done
work="$(mktemp -d "$PWD/.build/probe.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library -Osize -sdk "$(scripts/swift-project.sh sdk-path)" \
    -target "$(uname -m)-apple-macosx15.0" -I "$build/Modules" -I Sources/CArchive \
    "Tests/Support/$probe.swift" "${objects[@]}" -larchive -o "$work/$probe"
"$work/$probe"
