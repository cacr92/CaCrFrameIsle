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

if [[ ${1:-} == --stdin ]]; then
    read_version
    exit 0
fi

current=$(read_version < Config/Version.xcconfig)
if [[ $# == 0 ]]; then
    echo "$current"
    exit 0
fi
if [[ $# == 1 && $1 == --dmg ]]; then
    # 文件名描述验收过的目标平台和架构，不随打包机的环境变量变化。
    printf 'CaCrFrameIsle-%s-macOS-arm64.dmg\n' "$current"
    exit 0
fi

# Use the push base, not HEAD^, so a multi-commit push is compared as a whole.
[[ $# == 1 && $1 =~ ^[0-9a-f]{40}$ ]] || exit 2
if [[ "$1" == 0000000000000000000000000000000000000000 ]]; then
    echo 'changed=false'
    exit 0
fi
previous=$(git show "$1:Config/Version.xcconfig" | read_version)
if [[ "$previous" == "$current" ]]; then
    echo 'changed=false'
else
    echo 'changed=true'
fi
