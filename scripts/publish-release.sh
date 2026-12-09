#!/bin/bash
set -euo pipefail

version="${1:?A release version is required.}"
asset_directory="${2:?A release asset directory is required.}"
: "${GITHUB_SHA:?A tested commit is required.}"
: "${GH_REPO:?A GitHub repository is required.}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]]
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]

tag="v$version"
tag_ref="refs/tags/$tag"
zip="PluginShelf-$version-universal.zip"
pkg="PluginShelf-$version-universal.pkg"
manifest=SHA256SUMS.txt
asset_names=("$zip" "$pkg" "$manifest")
marker="<!-- pluginshelf-release $GITHUB_SHA -->"

verify_assets() {
    (
        cd "$1"
        computed=$(shasum -a 256 "$zip" "$pkg")
        recorded=$(cat "$manifest")
        [[ "$computed" == "$recorded" ]]
    )
}

read_tag() {
    local refs
    refs=$(git ls-remote --tags origin "$tag_ref" "$tag_ref^{}") || return
    printf '%s\n' "$refs" | awk -v ref="$tag_ref" '
        $2 == ref { direct = $1 }
        $2 == ref "^{}" { peeled = $1 }
        END { print (peeled != "" ? peeled : direct) }
    '
}

verify_tag_target() {
    local tagged_commit
    tagged_commit=$(read_tag) || return
    if [[ -n "$tagged_commit" && "$tagged_commit" != "$GITHUB_SHA" ]]; then
        printf '%s points to %s instead of the tested commit %s.\n' "$tag" "$tagged_commit" "$GITHUB_SHA" >&2
        return 1
    fi
}

verify_assets "$asset_directory"
verify_tag_target
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if gh release view "$tag" --json isDraft,targetCommitish,body > "$work/existing.json"; then
    if ! jq -e '.isDraft' "$work/existing.json" >/dev/null; then
        printf 'Release %s is already published.\n' "$tag"
        exit 0
    fi
    if ! jq -e --arg sha "$GITHUB_SHA" --arg marker "$marker" \
        '.targetCommitish == $sha and (.body | contains($marker))' "$work/existing.json" >/dev/null; then
        printf 'An unrelated draft already exists for %s.\n' "$tag" >&2
        exit 1
    fi
else
    if [[ -s "docs/release-$version.md" ]]; then
        cp "docs/release-$version.md" "$work/notes.md"
    else
        printf '# PluginShelf %s\n\n适用于 macOS 15 或更新版本，支持 Apple 芯片和 Intel Mac。\n' "$version" > "$work/notes.md"
    fi
    printf '\n%s\n' "$marker" >> "$work/notes.md"
    gh release create "$tag" --draft --target "$GITHUB_SHA" \
        --title "PluginShelf $version" --notes-file "$work/notes.md"
fi

asset_paths=()
for asset in "${asset_names[@]}"; do
    asset_paths+=("$asset_directory/$asset")
done
gh release upload "$tag" "${asset_paths[@]}" --clobber

expected_names=$(printf '%s\n' "${asset_names[@]}" | sort)
uploaded_names=$(gh release view "$tag" --json assets --jq '.assets[].name' | sort)
[[ "$uploaded_names" == "$expected_names" ]]
gh release download "$tag" --dir "$work" --pattern "$zip" --pattern "$pkg" --pattern "$manifest"
cmp "$asset_directory/$manifest" "$work/$manifest"
verify_assets "$work"

verify_tag_target
printf 'Verified draft %s for %s at %s.\n' "$tag" "$GH_REPO" "$GITHUB_SHA"
