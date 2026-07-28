#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
version=$(tr -d '[:space:]' < "$project_dir/VERSION")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]] || {
    echo "VERSION is not valid SemVer: $version" >&2
    exit 1
}
if [[ -n ${1:-} && $1 != "v$version" ]]; then
    echo "Tag $1 does not match VERSION v$version" >&2
    exit 1
fi
echo "$version"
