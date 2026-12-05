#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
derived="$PWD/build/DerivedData"
out="${BAT_OUTPUT_DIR:-$PWD/build/releases}"
mkdir -p "$out"
out=$(cd "$out" && pwd)
stage=$(mktemp -d "$out/.bat-package.XXXXXX")
trap 'rm -rf "$stage"' EXIT

settings=("CONFIGURATION_BUILD_DIR=$stage/products" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64')
if [[ -n "${BAT_NOTARY_PROFILE:-}" && "${BAT_SIGN_IDENTITY:-}" != "Developer ID Application:"* ]]; then
    echo "Notarization requires a Developer ID Application signing identity." >&2
    exit 2
fi
if [[ -n "${BAT_SIGN_IDENTITY:-}" ]]; then
    settings+=("CODE_SIGN_IDENTITY=$BAT_SIGN_IDENTITY" ENABLE_HARDENED_RUNTIME=YES OTHER_CODE_SIGN_FLAGS=--timestamp)
else
    settings+=(CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO)
fi
if [[ -n "${BAT_BUILD:-}" ]]; then settings+=("CURRENT_PROJECT_VERSION=$BAT_BUILD"); fi
if [[ -n "${BAT_VERSION:-}" ]]; then settings+=("MARKETING_VERSION=$BAT_VERSION"); fi
if [[ -n "${BAT_BUNDLE_ID:-}" ]]; then settings+=("PRODUCT_BUNDLE_IDENTIFIER=$BAT_BUNDLE_ID"); fi

feed="${BAT_UPDATE_FEED:-}"
key="${BAT_UPDATE_KEY_FILE:-}"
prefix="${BAT_DOWNLOAD_PREFIX:-}"
public_key=""
if [[ -n "$feed$key$prefix" ]]; then
    : "${feed:?Set BAT_UPDATE_FEED to the appcast URL}"
    : "${prefix:?Set BAT_DOWNLOAD_PREFIX to the directory URL for the DMG}"
    : "${key:?Set BAT_UPDATE_KEY_FILE to the path of the Sparkle signing seed}"
    public_key=$(swift scripts/update-signature.swift "$key" "$feed" "$prefix")
fi
settings+=("BAT_UPDATE_FEED=$feed" "BAT_UPDATE_PUBLIC_KEY=$public_key")
xcodebuild -project Deskling.xcodeproj -scheme Deskling -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$derived" -disableAutomaticPackageResolution "${settings[@]}" build

app="$stage/products/Deskling.app"
info="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$info")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$info")
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ && "$build" =~ ^[1-9][0-9]*$ ]] || { echo 'Invalid version or build number' >&2; exit 2; }
result="$out/$version-$build"
[[ ! -e "$result" ]] || { echo "Output already exists: $result" >&2; exit 1; }
mkdir "$stage/volume" "$stage/release"
ditto "$app" "$stage/volume/Deskling.app"
codesign --verify --strict --deep "$stage/volume/Deskling.app"
architectures=" $(lipo -archs "$stage/volume/Deskling.app/Contents/MacOS/Deskling") "
for arch in arm64 x86_64; do
    [[ "$architectures" == *" $arch "* ]] || { echo "BAT is missing its $arch executable" >&2; exit 1; }
done
if [[ -n "${BAT_NOTARY_PROFILE:-}" ]]; then
    ditto -c -k --keepParent "$stage/volume/Deskling.app" "$stage/Deskling.zip"
    xcrun notarytool submit "$stage/Deskling.zip" --keychain-profile "$BAT_NOTARY_PROFILE" --wait
    xcrun stapler staple "$stage/volume/Deskling.app"
    xcrun stapler validate "$stage/volume/Deskling.app"
fi
ln -s /Applications "$stage/volume/Applications"
filename="Deskling-$version-$build.dmg"
dmg="$stage/release/$filename"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Deskling $version" -srcfolder "$stage/volume" "$dmg"
if [[ -n "${BAT_NOTARY_PROFILE:-}" ]]; then
    codesign --sign "$BAT_SIGN_IDENTITY" --timestamp "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$BAT_NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
hdiutil verify -quiet "$dmg"

if [[ -n "$feed" ]]; then
    sparkle="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
    "$sparkle/generate_appcast" --ed-key-file "$key" --download-url-prefix "${prefix%/}/" \
        --maximum-deltas 0 "$stage/release"
    swift scripts/update-signature.swift "$info" "$stage/release/appcast.xml" "$dmg" "${prefix%/}/$filename"
    cp "$dmg" "$stage/release/Deskling.dmg"
    cp "$dmg" "$stage/release/BAT.dmg"
fi
mv "$stage/release" "$result"
echo "Package ready at $result/$filename"
