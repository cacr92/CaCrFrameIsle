#!/usr/bin/env bash
set -euo pipefail

name=CaCrFrameIsle
app=${1:?请指定应用路径}
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/$name"
version=$("$(dirname "$0")/version.sh")
requirement='identifier "com.cacr.frameisle"'
verify_nested=(codesign --verify --strict --arch arm64)
local_signing=false
if [[ $# == 2 ]]; then
    [[ "$2" =~ ^[[:xdigit:]]{40}$ ]] || { echo '签名身份指纹无效。' >&2; exit 1; }
    requirement+=" and certificate leaf = H\"$2\""
    verify_nested+=(-R="certificate leaf = H\"$2\"")
    local_signing=true
fi
codesign --verify --strict --arch arm64 --deep -R="$requirement" "$app"

[[ -x "$binary" && -s "$app/Contents/Resources/AppIcon.icns" ]] || {
    echo "缺少可执行文件或白底图标 · $app" >&2
    exit 1
}
public_key=$(plutil -extract SUPublicEDKey raw -o - "$(dirname "$0")/../CaCrFrameIsle/Resources/Info.plist")
plutil -convert json -o - "$plist" | jq -e --arg name "$name" --arg version "$version" --arg key "$public_key" '
    .CFBundleIdentifier == "com.cacr.frameisle" and .CFBundleExecutable == $name and
    .CFBundleShortVersionString == $version and .CFBundleVersion == $version and .CFBundleIconName == "AppIcon" and
    .SUFeedURL == "https://github.com/cacr92/CaCrFrameIsle/releases/latest/download/appcast.xml" and
    .SUPublicEDKey == $key and ($key | test("^[A-Za-z0-9+/]{43}=$")) and
    .SUEnableInstallerLauncherService and .SUEnableDownloaderService and
    .SURequireSignedFeed and .SURequireFeedBundleIdentifier and .SUVerifyUpdateBeforeExtraction and
    .SUSignedFeedFailureExpirationInterval == 0 and .SUAllowsKeyRotationBeforeExtraction == false
' >/dev/null || { echo "应用标识、图标、更新配置或版本与工程不符，预期版本 $version。" >&2; exit 1; }

framework="$app/Contents/Frameworks/Sparkle.framework"
sparkle="$framework/Versions/B"
[[ -s "$app/Contents/Resources/Sparkle-LICENSE.txt" ]] || { echo '缺少 Sparkle 许可。' >&2; exit 1; }
[[ -s "$app/Contents/Resources/Media-LICENSE.txt" ]] || { echo "缺少视频组件许可。" >&2; exit 1; }
verify_runtime() {
    codesign -dvv --arch arm64 "$1" 2>&1 | grep -E '^CodeDirectory .*flags=.*runtime' >/dev/null ||
        { echo "$1 缺少 arm64 架构或强化运行时。" >&2; exit 1; }
}

verify_arm64_binary() {
    [[ $(lipo -archs "$1") == arm64 ]] || { echo "$1 必须是单一 arm64 架构。" >&2; exit 1; }
}

for item in "$framework" "$sparkle/Autoupdate" "$sparkle/Updater.app" "$sparkle/XPCServices/"{Installer,Downloader}.xpc; do
    "${verify_nested[@]}" "$item"
    verify_runtime "$item"
done

while read -r _ library; do
    file="$app/Contents/Frameworks/$library"
    verify_arm64_binary "$file"
    "${verify_nested[@]}" "$file"
    verify_runtime "$file"
done < "$(dirname "$0")/../Config/MPV/libraries.sha256"

verify_arm64_binary "$binary"
verify_runtime "$app"
# 读取 arm64 实际签名，确保关闭默认权限注入后仍保留沙盒和只读访问。
codesign -d --arch arm64 --entitlements - --xml "$app" 2>/dev/null |
    plutil -convert json -o - - |
    jq -e --argjson localSigning "$local_signing" '. == ({
        "com.apple.security.app-sandbox": true,
        "com.apple.security.files.bookmarks.app-scope": true,
        "com.apple.security.files.user-selected.read-only": true,
        "com.apple.security.temporary-exception.mach-lookup.global-name": [
            "com.cacr.frameisle-spks", "com.cacr.frameisle-spki"
        ]
    } + if $localSigning then {"com.apple.security.cs.disable-library-validation": true} else {} end)' \
    >/dev/null || { echo "arm64 的沙盒权限缺失或带有额外权限。" >&2; exit 1; }
echo "已验证 $name $version · arm64 · 强化运行时与只读沙盒 · $app"
