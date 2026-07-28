#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
configuration=${1:-release}
version=$(tr -d '[:space:]' < "$project_dir/VERSION")
build_number=${LILLY_BUILD_NUMBER:-$(git -C "$project_dir" rev-list --count HEAD)}
identity=${LILLY_CODE_SIGN_IDENTITY:--}
output_dir="$project_dir/build"
app_dir="$output_dir/Lilly.app"
sparkle_source="$project_dir/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
sparkle_license="$project_dir/.build/checkouts/Sparkle/LICENSE"

[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]] || {
    echo "Invalid VERSION: $version" >&2
    exit 1
}
[[ $build_number =~ ^[1-9][0-9]*$ ]] || {
    echo "LILLY_BUILD_NUMBER must be a positive integer" >&2
    exit 1
}

cd "$project_dir"
swift build -c "$configuration" --product Lilly
bin_dir=$(swift build -c "$configuration" --show-bin-path)
[[ -f "$bin_dir/Lilly" ]] || { echo "Built Lilly executable is missing" >&2; exit 1; }
[[ -d "$sparkle_source" ]] || { echo "Sparkle framework is missing; run swift package resolve" >&2; exit 1; }
[[ -f "$sparkle_license" ]] || { echo "Sparkle license is missing; run swift package resolve" >&2; exit 1; }

rm -rf -- "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Frameworks"
mkdir -p "$app_dir/Contents/Resources/ThirdPartyLicenses"
install -m 755 "$bin_dir/Lilly" "$app_dir/Contents/MacOS/Lilly"
install -m 644 "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
install -m 644 "$project_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
install -m 644 "$project_dir/LICENSE" "$app_dir/Contents/Resources/LICENSE.txt"
install -m 644 "$project_dir/NOTICE" "$app_dir/Contents/Resources/NOTICE.txt"
install -m 644 "$project_dir/Resources/LillyReleaseSigners" "$app_dir/Contents/Resources/LillyReleaseSigners"
install -m 755 "$project_dir/Scripts/source-update.sh" "$app_dir/Contents/Resources/source-update.sh"
install -m 644 "$sparkle_license" "$app_dir/Contents/Resources/ThirdPartyLicenses/Sparkle-LICENSE.txt"
ditto "$sparkle_source" "$app_dir/Contents/Frameworks/Sparkle.framework"

plutil -replace CFBundleShortVersionString -string "$version" "$app_dir/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$build_number" "$app_dir/Contents/Info.plist"
if [[ $identity == "-" ]]; then
    plutil -replace LillyUpdateChannel -string source "$app_dir/Contents/Info.plist"
    plutil -replace SUEnableAutomaticChecks -bool false "$app_dir/Contents/Info.plist"
else
    plutil -replace LillyUpdateChannel -string sparkle "$app_dir/Contents/Info.plist"
    plutil -replace SUEnableAutomaticChecks -bool true "$app_dir/Contents/Info.plist"
fi
if ! otool -l "$app_dir/Contents/MacOS/Lilly" | grep -Fq '@executable_path/../Frameworks'; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$app_dir/Contents/MacOS/Lilly"
fi

sign() {
    if [[ $identity == "-" ]]; then
        codesign --force --sign - --timestamp=none --preserve-metadata=entitlements "$1"
    else
        codesign --force --sign "$identity" --options runtime --timestamp --preserve-metadata=entitlements "$1"
    fi
}

framework="$app_dir/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$framework/XPCServices/Downloader.xpc"
sign "$framework/XPCServices/Installer.xpc"
sign "$framework/Updater.app"
sign "$framework/Autoupdate"
sign "$app_dir/Contents/Frameworks/Sparkle.framework"
if [[ $identity == "-" ]]; then
    codesign --force --sign - --timestamp=none \
        --entitlements "$project_dir/Resources/Lilly.entitlements" "$app_dir"
else
    codesign --force --sign "$identity" --options runtime --timestamp \
        --entitlements "$project_dir/Resources/Lilly.entitlements" "$app_dir"
fi

codesign --verify --strict --verbose=2 "$app_dir"
printf '%s\n' "$app_dir"
