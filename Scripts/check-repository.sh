#!/bin/bash
set -euo pipefail

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"

for path in $(git ls-files); do
    case "$path" in
        *.jsonl|*.sqlite|*.sqlite3|*.p12|*.p8|*.pem|*.key|.env|.env.*|auth.json|*/auth.json|build/*|.build/*|*.DS_Store)
            echo "Forbidden tracked path: $path" >&2
            exit 1
            ;;
    esac
    size=$(git cat-file -s "HEAD:$path" 2>/dev/null || wc -c < "$path")
    if (( size > 5242880 )); then
        echo "Tracked file exceeds 5 MiB: $path" >&2
        exit 1
    fi
done

if git grep -nE '/Users/[^/]+/' -- ':!Scripts/check-repository.sh' ':!docs/superpowers/specs/*' ':!PLAN.md' ':!PUBLIC_RELEASE_PLAN.md'; then
    echo "Tracked source contains a private absolute home path" >&2
    exit 1
fi
echo "Repository boundary checks passed"
