#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
configuration=${1:-release}
output_dir="$project_dir/build"
app_dir="$output_dir/Lilly.app"
if [ -e "$app_dir" ]; then
    app_dir="$output_dir/Lilly-$(date +%Y%m%d-%H%M%S).app"
fi

cd "$project_dir"
swift build -c "$configuration"

mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$project_dir/.build/$configuration/Lilly" "$app_dir/Contents/MacOS/Lilly"
cp "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
cp "$project_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$app_dir"

printf '%s\n' "$app_dir"
