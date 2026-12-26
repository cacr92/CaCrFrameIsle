#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

read_version() {
    awk '
        { sub(/\/\/.*/, "") }
        /^[[:space:]]*$/ { next }
        /^[[:space:]]*MARKETING_VERSION[[:space:]]*=[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+[[:space:]]*$/ {
            sub(/^[^=]*=[[:space:]]*/, "")
            sub(/[[:space:]]*$/, "")
            version = $0
            count++
            next
        }
        { invalid = 1 }
        END {
            if (invalid || count != 1) {
                print "Expected one MARKETING_VERSION = X.Y.Z in Config/Version.xcconfig" > "/dev/stderr"
                exit 1
            }
            print version
        }
    '
}

current=$(read_version < Config/Version.xcconfig)
if [[ $# == 0 ]]; then
    echo "$current"
    exit 0
fi

# Use the push base, not HEAD^, so a multi-commit push is compared as a whole.
[[ $# == 1 && $1 =~ ^[0-9a-f]{40}$ ]] || exit 2
previous=$(git show "$1:Config/Version.xcconfig" | read_version)
if [[ "$previous" == "$current" ]]; then
    echo 'changed=false'
else
    echo 'changed=true'
fi
