#!/usr/bin/env bash
# 只在构建阶段获取固定版本的 IINA 通用库。每个二进制均有独立摘要。
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
manifest="$root/Config/MPV/libraries.sha256"
target="${1:?缺少依赖目录}"
check() {
    [[ -d "$1" ]] && (cd "$1" && shasum --status -a 256 -c "$manifest")
}
if check "$target" 2>/dev/null; then exit 0; fi
mkdir -p "$(dirname "$target")"
work=$(mktemp -d "$(dirname "$target")/mpv.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
source_dir=${FRAMEISLE_MPV_LIBS:-}
if ! check "$source_dir" 2>/dev/null; then
    uri=https://github.com/iina/iina/releases/download/v1.5.2/IINA.v1.5.2.dmg
    sha=59f72c0ce3d70f929ced4e4343124705db55fb2aa1acf46d7c8dd1e5b7134b17
    curl -fsSL --proto '=https' --retry 2 --max-time 300 -o "$work/iina.dmg" "$uri"
    echo "$sha  $work/iina.dmg" | shasum -a 256 -c -
    case "$(uname -m)" in
        arm64) archive=7z2606-mac.tar.xz
            tool_sha=b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd ;;
        x86_64) archive=7z2606-mac-x64.tar.xz
            tool_sha=3af68b124052da7fc2a246c96b0bea6a68bfee389baa788f4cead1a133445586 ;;
        *) echo 'error: 不支持的构建平台。' >&2; exit 1 ;;
    esac
    curl -fsSL --proto '=https' --retry 2 --max-time 120 -o "$work/7zz.tar.xz" \
        "https://github.com/ip7z/7zip/releases/download/26.06/$archive"
    echo "$tool_sha  $work/7zz.tar.xz" | shasum -a 256 -c -
    tar -xf "$work/7zz.tar.xz" -C "$work" 7zz
    source_dir="$work/runtime"
    "$work/7zz" e -y "-o$source_dir" "$work/iina.dmg" -r 'lib*.dylib' >/dev/null
    check "$source_dir" || { echo 'error: IINA 依赖校验失败。' >&2; exit 1; }
fi
mkdir -p "$target"
while read -r _ name; do
    [[ "$name" =~ ^lib[A-Za-z0-9._+-]+\.dylib$ && ! -L "$source_dir/$name" && ! -L "$target/$name" ]]
    cp -X "$source_dir/$name" "$target/$name"
done < "$manifest"
check "$target"
