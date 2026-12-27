#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

awk -v version="$(./script/version.sh)" '
    /^## / { section = $2; next }
    section == version || section == "未发布" {
        sub(/^### /, "")
        notes[section] = notes[section] $0 "\n"
    }
    END { printf "%s", notes[version] ? notes[version] : notes["未发布"] }
' CHANGELOG.md
