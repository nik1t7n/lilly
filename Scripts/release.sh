#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=$(tr -d '[:space:]' < "$project_dir/VERSION")
build_number=${LILLY_BUILD_NUMBER:-$(git -C "$project_dir" rev-list --count HEAD)}
identity=${LILLY_CODE_SIGN_IDENTITY:-}
notary_profile=${LILLY_NOTARY_PROFILE:-}
sparkle_account=${LILLY_SPARKLE_KEY_ACCOUNT:-com.nik1t7n.Lilly}
release_dir="$project_dir/build/release/$version"
app="$project_dir/build/Lilly.app"

[[ -n $identity ]] || { echo "Set LILLY_CODE_SIGN_IDENTITY to a Developer ID Application identity" >&2; exit 1; }
[[ -n $notary_profile ]] || { echo "Set LILLY_NOTARY_PROFILE to a valid notarytool keychain profile" >&2; exit 1; }
security find-identity -v -p codesigning | grep -Fq "$identity" || {
    echo "Code-signing identity is not installed: $identity" >&2
    exit 1
}
[[ -z $(git -C "$project_dir" status --porcelain --untracked-files=normal) ]] || {
    echo "Release from a clean working tree" >&2
    exit 1
}

rm -rf -- "$release_dir"
mkdir -p "$release_dir"
LILLY_BUILD_NUMBER="$build_number" LILLY_CODE_SIGN_IDENTITY="$identity" \
    "$project_dir/Scripts/build-app.sh" release
LILLY_REQUIRE_DISTRIBUTION_SIGNATURE=1 "$project_dir/Scripts/verify-release.sh" "$app"

submission=$(mktemp -d "${TMPDIR:-/tmp}/lilly-release.XXXXXX")
trap 'rm -rf -- "$submission"' EXIT
ditto -c -k --keepParent "$app" "$submission/Lilly-notarization.zip"
xcrun notarytool submit "$submission/Lilly-notarization.zip" --keychain-profile "$notary_profile" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"

zip_name="Lilly-$version.zip"
dmg_name="Lilly-$version.dmg"
ditto -c -k --keepParent "$app" "$release_dir/$zip_name"
mkdir "$submission/dmg"
ditto "$app" "$submission/dmg/Lilly.app"
ln -s /Applications "$submission/dmg/Applications"
hdiutil create -quiet -volname Lilly -srcfolder "$submission/dmg" -ov -format UDZO "$release_dir/$dmg_name"
codesign --force --sign "$identity" --timestamp "$release_dir/$dmg_name"
xcrun notarytool submit "$release_dir/$dmg_name" --keychain-profile "$notary_profile" --wait
xcrun stapler staple "$release_dir/$dmg_name"
xcrun stapler validate "$release_dir/$dmg_name"
codesign --verify --verbose=2 "$release_dir/$dmg_name"
spctl --assess --type install --verbose=2 "$release_dir/$dmg_name"

mkdir "$submission/appcast"
cp "$release_dir/$zip_name" "$submission/appcast/$zip_name"
cp "$project_dir/CHANGELOG.md" "$submission/appcast/Lilly-$version.md"
appcast_tool="$project_dir/.build/artifacts/sparkle/Sparkle/bin/generate_appcast"
appcast_args=(
    --download-url-prefix "https://github.com/nik1t7n/lilly/releases/download/v$version/"
    --embed-release-notes
    --link "https://github.com/nik1t7n/lilly"
    -o "$release_dir/appcast.xml"
    "$submission/appcast"
)
if [[ -n ${LILLY_SPARKLE_PRIVATE_KEY:-} ]]; then
    printf '%s' "$LILLY_SPARKLE_PRIVATE_KEY" | "$appcast_tool" --ed-key-file - "${appcast_args[@]}"
else
    "$appcast_tool" --account "$sparkle_account" "${appcast_args[@]}"
fi

(
    cd "$release_dir"
    shasum -a 256 "$zip_name" "$dmg_name" appcast.xml > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
echo "Release artifacts ready: $release_dir"
