#!/usr/bin/env bash
set -euo pipefail

name=CaCrFrameIsle
app=${1:?请指定应用路径}
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/$name"
version=$("$(dirname "$0")/version.sh")
requirement='identifier "com.cacr.frameisle"'
if [[ $# == 2 ]]; then
    [[ "$2" =~ ^[[:xdigit:]]{40}$ ]] || { echo '签名身份指纹无效。' >&2; exit 1; }
    requirement+=" and certificate leaf = H\"$2\""
fi
codesign --verify --strict --all-architectures -R="$requirement" "$app"

[[ -x "$binary" && -s "$app/Contents/Resources/AppIcon.icns" ]] || {
    echo "缺少可执行文件或白底图标 · $app" >&2
    exit 1
}
plutil -convert json -o - "$plist" | jq -e --arg name "$name" --arg version "$version" '
    .CFBundleIdentifier == "com.cacr.frameisle" and .CFBundleExecutable == $name and
    .CFBundleShortVersionString == $version and .CFBundleIconName == "AppIcon"
' >/dev/null || { echo "应用标识、图标或版本与工程不符，预期版本 $version。" >&2; exit 1; }

architectures=$(lipo -archs "$binary")
for arch in arm64 x86_64; do
    grep -qw "$arch" <<<"$architectures" || { echo "缺少 $arch 架构。" >&2; exit 1; }
    codesign -dvv --arch "$arch" "$app" 2>&1 | grep -E '^CodeDirectory .*flags=.*runtime' >/dev/null ||
        { echo "$arch 未启用强化运行时。" >&2; exit 1; }
    # 逐个读取实际签名。关掉 Xcode 的默认注入后，沙盒和只读权限仍须存在。
    codesign -d --arch "$arch" --entitlements - --xml "$app" 2>/dev/null |
        plutil -convert json -o - - |
        jq -e '. == {
            "com.apple.security.app-sandbox": true,
            "com.apple.security.files.bookmarks.app-scope": true,
            "com.apple.security.files.user-selected.read-only": true
        }' >/dev/null || { echo "$arch 的沙盒权限缺失或带有额外权限。" >&2; exit 1; }
done
echo "已验证 $name $version · arm64 + x86_64 · 强化运行时与只读沙盒 · $app"
