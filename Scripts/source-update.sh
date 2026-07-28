#!/bin/bash
set -euo pipefail

tag=${1:-}
existing_pid=${2:-}
allowed_signers=${3:-}
repository=https://github.com/nik1t7n/lilly.git
log_dir="$HOME/Library/Logs/Lilly"
log_file="$log_dir/source-update.log"

mkdir -p "$log_dir"
exec >>"$log_file" 2>&1
echo "[$(date -u +%FT%TZ)] Starting source update to $tag"

[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]] || {
    echo "Invalid release tag: $tag" >&2
    exit 1
}
[[ $existing_pid =~ ^[1-9][0-9]*$ ]] || { echo "Invalid Lilly process ID" >&2; exit 1; }
[[ -f $allowed_signers ]] || { echo "Bundled release signer list is missing" >&2; exit 1; }
command -v git >/dev/null || { echo "Git is required" >&2; exit 1; }
command -v swift >/dev/null || { echo "Swift is required; install Xcode" >&2; exit 1; }

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/lilly-source-update.XXXXXX")
trap 'rm -rf -- "$work_dir"' EXIT
checkout="$work_dir/lilly"

git clone --filter=blob:none --no-checkout "$repository" "$checkout"
git -C "$checkout" fetch --force origin "refs/tags/$tag:refs/tags/$tag"
[[ $(git -C "$checkout" cat-file -t "refs/tags/$tag") == tag ]] || {
    echo "Release must be an annotated signed tag" >&2
    exit 1
}
git -C "$checkout" \
    -c gpg.format=ssh \
    -c gpg.ssh.allowedSignersFile="$allowed_signers" \
    verify-tag "$tag"
git -C "$checkout" checkout --detach "$tag"

version=$(tr -d '[:space:]' < "$checkout/VERSION")
[[ $tag == "v$version" ]] || {
    echo "Tag $tag does not match VERSION $version" >&2
    exit 1
}

LILLY_EXISTING_PID="$existing_pid" "$checkout/Scripts/install-from-source.sh"
echo "[$(date -u +%FT%TZ)] Source update completed"
