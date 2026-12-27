#!/usr/bin/env bash
# 入队前冻结 SwiftPM 的官方二进制，避免在共享测试机中拉取源码或依赖全局 Git 缓存。
set -euo pipefail
cd "$(dirname "$0")/.."

package=$(xcrun swift package --package-path Config/Sparkle dump-package)
url=$(jq -er '.targets[0].url' <<<"$package")
checksum=$(jq -er '.targets[0].checksum' <<<"$package")
archive=dist/dependencies/Sparkle.zip
valid() {
    [[ -f "$1" && ! -L "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" == "$checksum" ]]
}
if valid "$archive"; then exit 0; fi

mkdir -p dist/dependencies
tmp=$(mktemp "$archive.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
cached="$HOME/Library/Caches/org.swift.swiftpm/artifacts/${url//[^a-zA-Z0-9]/_}"
if valid "$cached"; then
    cp "$cached" "$tmp"
else
    curl --fail --location --proto '=https' --retry 2 --max-time 300 --silent --show-error "$url" -o "$tmp"
fi
valid "$tmp" || { echo 'Sparkle 下载文件的 SHA-256 校验失败，未提交测试任务。' >&2; exit 1; }
mv -f "$tmp" "$archive"
