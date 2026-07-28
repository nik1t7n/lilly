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
        /usr/bin/open -n "$destination"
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

running_pids=$({
    [[ -n $existing_pid ]] && echo "$existing_pid"
    pgrep -f -x "$destination/Contents/MacOS/Lilly" || true
} | sort -u)
if [[ -n $running_pids ]]; then
    for pid in $running_pids; do kill -TERM "$pid" 2>/dev/null || true; done
    for _ in {1..60}; do
        still_running=0
        for pid in $running_pids; do kill -0 "$pid" 2>/dev/null && still_running=1; done
        [[ $still_running == 0 ]] && break
        sleep 0.5
    done
    for pid in $running_pids; do
        kill -0 "$pid" 2>/dev/null && {
            echo "Lilly did not quit; the existing app was left untouched" >&2
            exit 1
        }
    done
fi

mkdir -p "$rollback_root"
rm -rf -- "$rollback"
if [[ -d $destination ]]; then
    ditto "$destination" "$rollback"
fi

replacement_started=1
rm -rf -- "$destination"
mv "$stage" "$destination"

/usr/bin/open -n "$destination"
new_pid=
for _ in {1..20}; do
    new_pid=$(pgrep -f -x "$destination/Contents/MacOS/Lilly" | head -1 || true)
    [[ -n $new_pid ]] && break
    sleep 0.25
done
sleep 2
if [[ -z $new_pid ]] || ! kill -0 "$new_pid" 2>/dev/null; then
    rm -rf -- "$destination"
    if [[ -d $rollback ]]; then
        ditto "$rollback" "$destination"
        /usr/bin/open -n "$destination"
    fi
    echo "The updated Lilly failed to launch; the previous app was restored" >&2
    exit 1
fi

completed=1
echo "Installed $(plutil -extract CFBundleShortVersionString raw "$destination/Contents/Info.plist") at $destination"
