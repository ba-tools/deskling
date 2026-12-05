#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=ba-tools/deskling
version=$(awk '/MARKETING_VERSION:/ {print $2}' project.yml)
build=$(awk '/CURRENT_PROJECT_VERSION:/ {print $2}' project.yml)
tag="v$version"
root="https://github.com/$repo/releases"
export BAT_UPDATE_FEED="$root/latest/download/appcast.xml" BAT_DOWNLOAD_PREFIX="$root/download/$tag/"
: "${BAT_UPDATE_KEY_FILE:?Set the path to the BAT release signing key}"
key=$(swift scripts/update-signature.swift "$BAT_UPDATE_KEY_FILE" "$BAT_UPDATE_FEED" "$BAT_DOWNLOAD_PREFIX")
[[ "$key" == "$(cat scripts/update-public-key.txt)" ]] || { echo "Wrong key for the BAT update channel" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit the release source first" >&2; exit 1; }
head=$(git rev-parse HEAD)
[[ "$(gh api "repos/$repo/commits/main" --jq .sha)" == "$head" ]] || { echo "Push this commit to public main first" >&2; exit 1; }
checked=$(gh run list -R "$repo" --workflow check.yml --branch main --event push --commit "$head" \
    --limit 1 --json conclusion --jq '.[0].conclusion')
[[ "$checked" == success ]] || { echo "Wait for Mac build and tests to pass on this commit" >&2; exit 1; }
if gh api "repos/$repo/git/ref/tags/$tag" >/dev/null 2>&1; then
    [[ "$(gh api "repos/$repo/commits/$tag" --jq .sha)" == "$head" ]] || { echo "Tag points to another commit" >&2; exit 1; }
fi
if gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft > /dev/null 2>&1; then
    [[ "$(gh release view "$tag" -R "$repo" --json isDraft --jq .isDraft)" == true ]] || { echo "Release already published" >&2; exit 1; }
fi
# A fresh build prevents uploading a stale DMG from a previous commit.
export BAT_OUTPUT_DIR
BAT_OUTPUT_DIR=$(mktemp -d)
trap 'rm -rf "$BAT_OUTPUT_DIR"' EXIT
export BAT_VERSION="$version" BAT_BUILD="$build" BAT_BUNDLE_ID=org.batools.bat
scripts/package-macos.sh
dir="$BAT_OUTPUT_DIR/$version-$build"
if ! gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
    gh release create "$tag" -R "$repo" --draft --target "$head" --title "Deskling $version" --notes-file CHANGELOG.md
fi
gh release edit "$tag" -R "$repo" --target "$head"
gh release upload "$tag" -R "$repo" --clobber "$dir/BAT.dmg" "$dir/Deskling.dmg" "$dir/Deskling-$version-$build.dmg" "$dir/appcast.xml"
gh release edit "$tag" -R "$repo" --draft=false --latest
