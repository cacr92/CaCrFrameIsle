#!/usr/bin/env bash
set -euo pipefail

name=CaCrFrameIsle
app=${1:?请指定应用路径}
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/$name"
version=$("$(dirname "$0")/version.sh")
requirement='identifier "com.cacr.frameisle"'
verify_nested=(codesign --verify --strict --all-architectures)
local_signing=false
if [[ $# == 2 ]]; then
    [[ "$2" =~ ^[[:xdigit:]]{40}$ ]] || { echo '签名身份指纹无效。' >&2; exit 1; }
    requirement+=" and certificate leaf = H\"$2\""
    verify_nested+=(-R="certificate leaf = H\"$2\"")
    local_signing=true
fi
codesign --verify --strict --all-architectures --deep -R="$requirement" "$app"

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
for item in "$framework" "$sparkle/Autoupdate" "$sparkle/Updater.app" "$sparkle/XPCServices/"{Installer,Downloader}.xpc; do
    "${verify_nested[@]}" "$item"
    for arch in arm64 x86_64; do
        codesign -dvv --arch "$arch" "$item" 2>&1 | grep -E '^CodeDirectory .*flags=.*runtime' >/dev/null ||
            { echo "$item 缺少 $arch 架构或强化运行时。" >&2; exit 1; }
    done
done

while read -r _ library; do
    file="$app/Contents/Frameworks/$library"
    archs=$(lipo -archs "$file")
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || exit 1
    "${verify_nested[@]}" "$file"
    for arch in arm64 x86_64; do
        codesign -dvv --arch "$arch" "$file" 2>&1 | grep -E '^CodeDirectory .*flags=.*runtime' >/dev/null ||
            { echo "$library 缺少 $arch 强化运行时。" >&2; exit 1; }
    done
done < "$(dirname "$0")/../Config/MPV/libraries.sha256"

architectures=$(lipo -archs "$binary")
for arch in arm64 x86_64; do
    grep -qw "$arch" <<<"$architectures" || { echo "缺少 $arch 架构。" >&2; exit 1; }
    codesign -dvv --arch "$arch" "$app" 2>&1 | grep -E '^CodeDirectory .*flags=.*runtime' >/dev/null ||
        { echo "$arch 未启用强化运行时。" >&2; exit 1; }
    # 逐个读取实际签名。关掉 Xcode 的默认注入后，沙盒和只读权限仍须存在。
    codesign -d --arch "$arch" --entitlements - --xml "$app" 2>/dev/null |
        plutil -convert json -o - - |
        jq -e --argjson localSigning "$local_signing" '. == ({
            "com.apple.security.app-sandbox": true,
            "com.apple.security.files.bookmarks.app-scope": true,
            "com.apple.security.files.user-selected.read-only": true,
            "com.apple.security.temporary-exception.mach-lookup.global-name": [
                "com.cacr.frameisle-spks", "com.cacr.frameisle-spki"
            ]
        } + if $localSigning then {"com.apple.security.cs.disable-library-validation": true} else {} end)' \
        >/dev/null || { echo "$arch 的沙盒权限缺失或带有额外权限。" >&2; exit 1; }
done
echo "已验证 $name $version · arm64 + x86_64 · 强化运行时与只读沙盒 · $app"
