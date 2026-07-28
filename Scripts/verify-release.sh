#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app=${1:-"$project_dir/build/Lilly.app"}
version=$(tr -d '[:space:]' < "$project_dir/VERSION")
plist="$app/Contents/Info.plist"

[[ -d $app && -f $plist ]] || { echo "Lilly.app is missing: $app" >&2; exit 1; }
[[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" ]] || {
    echo "Bundle version does not match VERSION" >&2
    exit 1
}
[[ $(plutil -extract SUFeedURL raw "$plist") == "https://github.com/nik1t7n/lilly/releases/latest/download/appcast.xml" ]] || {
    echo "Unexpected update feed URL" >&2
    exit 1
}
[[ $(plutil -extract SUPublicEDKey raw "$plist") == "NyXbs5v4AuKrSIcG6zv8eT3I9OxYrguKyFVEMmYWkYQ=" ]] || {
    echo "Unexpected Sparkle public key" >&2
    exit 1
}
channel=$(plutil -extract LillyUpdateChannel raw "$plist")
if [[ ${LILLY_REQUIRE_DISTRIBUTION_SIGNATURE:-0} == 1 ]]; then
    [[ $channel == sparkle ]] || { echo "Developer ID builds must use the Sparkle channel" >&2; exit 1; }
else
    [[ $channel == source ]] || { echo "Source builds must use the source update channel" >&2; exit 1; }
    [[ -x $app/Contents/Resources/source-update.sh ]] || { echo "Source updater is missing" >&2; exit 1; }
    [[ -f $app/Contents/Resources/LillyReleaseSigners ]] || { echo "Release signer list is missing" >&2; exit 1; }
fi

codesign --verify --strict --verbose=2 "$app"
if [[ ${LILLY_REQUIRE_DISTRIBUTION_SIGNATURE:-0} == 1 ]]; then
    signature=$(codesign -dv --verbose=4 "$app" 2>&1)
    grep -Fq '(runtime)' <<<"$signature" || { echo "Hardened Runtime is missing" >&2; exit 1; }
    grep -Fq 'Authority=Developer ID Application:' <<<"$signature" || { echo "Developer ID signature is missing" >&2; exit 1; }
    grep -Eq 'TeamIdentifier=.+$' <<<"$signature" || { echo "Signing team identifier is missing" >&2; exit 1; }
fi
otool -L "$app/Contents/MacOS/Lilly" | grep -Fq '@rpath/Sparkle.framework'
lipo -archs "$app/Contents/MacOS/Lilly" | grep -qw arm64
if [[ ${LILLY_SKIP_LAUNCH_SMOKE:-0} != 1 ]]; then
    smoke_log=$(mktemp "${TMPDIR:-/tmp}/lilly-smoke.XXXXXX")
    "$app/Contents/MacOS/Lilly" -SUEnableAutomaticChecks NO >"$smoke_log" 2>&1 &
    smoke_pid=$!
    sleep 2
    if ! kill -0 "$smoke_pid" 2>/dev/null; then
        cat "$smoke_log" >&2
        rm -f -- "$smoke_log"
        echo "Lilly failed launch smoke test" >&2
        exit 1
    fi
    kill -TERM "$smoke_pid"
    wait "$smoke_pid" 2>/dev/null || true
    rm -f -- "$smoke_log"
fi
echo "Verified Lilly $version ($(plutil -extract CFBundleVersion raw "$plist"))"
