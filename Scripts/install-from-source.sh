#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
destination=${LILLY_INSTALL_DESTINATION:-/Applications/Lilly.app}
existing_pid=${LILLY_EXISTING_PID:-}
rollback_root=${LILLY_ROLLBACK_ROOT:-"$HOME/Library/Application Support/Lilly/UpdateRollback"}
rollback="$rollback_root/Lilly.app"
stage="$(dirname -- "$destination")/.Lilly.app.installing.$$"
replacement_started=0
completed=0

cleanup() {
    rm -rf -- "$stage"
    if [[ $replacement_started == 1 && $completed == 0 && ! -d $destination && -d $rollback ]]; then
        ditto "$rollback" "$destination"
        "$destination/Contents/MacOS/Lilly" >/dev/null 2>&1 &
    fi
}
trap cleanup EXIT

[[ -z $existing_pid || $existing_pid =~ ^[1-9][0-9]*$ ]] || {
    echo "LILLY_EXISTING_PID must be a positive process ID" >&2
    exit 1
}
[[ $destination == /*.app && $destination != /Applications.app ]] || {
    echo "LILLY_INSTALL_DESTINATION must be an absolute .app path" >&2
    exit 1
}
[[ -w $(dirname -- "$destination") ]] || {
    echo "Cannot write to $(dirname -- "$destination"). Install Lilly from an administrator account." >&2
    exit 1
}

cd "$project_dir"
swift package resolve
swift test
./Scripts/build-app.sh release
LILLY_SKIP_LAUNCH_SMOKE=1 ./Scripts/verify-release.sh build/Lilly.app

rm -rf -- "$stage"
ditto build/Lilly.app "$stage"
codesign --verify --strict --verbose=2 "$stage"

if [[ -n $existing_pid ]] && kill -0 "$existing_pid" 2>/dev/null; then
    kill -TERM "$existing_pid"
    for _ in {1..60}; do
        kill -0 "$existing_pid" 2>/dev/null || break
        sleep 0.5
    done
    kill -0 "$existing_pid" 2>/dev/null && {
        echo "Lilly did not quit; the existing app was left untouched" >&2
        exit 1
    }
fi

mkdir -p "$rollback_root"
rm -rf -- "$rollback"
if [[ -d $destination ]]; then
    ditto "$destination" "$rollback"
fi

replacement_started=1
rm -rf -- "$destination"
mv "$stage" "$destination"

"$destination/Contents/MacOS/Lilly" >/dev/null 2>&1 &
new_pid=$!
sleep 4
if ! kill -0 "$new_pid" 2>/dev/null; then
    rm -rf -- "$destination"
    if [[ -d $rollback ]]; then
        ditto "$rollback" "$destination"
        "$destination/Contents/MacOS/Lilly" >/dev/null 2>&1 &
    fi
    echo "The updated Lilly failed to launch; the previous app was restored" >&2
    exit 1
fi

completed=1
echo "Installed $(plutil -extract CFBundleShortVersionString raw "$destination/Contents/Info.plist") at $destination"
