#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=${1:-package}
case "$mode" in
    package|install) ;;
    distribution) keychain=${2:?缺少发布专用钥匙串} ;;
    *) echo '用法为 make package 或 make install' >&2; exit 2 ;;
esac

name=CaCrFrameIsle
if [[ $mode == distribution ]]; then
    identity=$(./script/signing.sh release-id "$keychain")
else
    identity=$(./script/signing.sh id)
fi
# 直接调用打包脚本也要重建并检查当前源码，不能复用上一次成功留下的应用。
./script/check.sh release
dmg="$name-$(./script/version.sh).dmg"
mkdir -p dist
work=$(mktemp -d "$PWD/dist/.package.XXXXXXXX")
mount=
stage="$work/source"
mounted=false

cleanup() {
    if [[ "$mounted" == true ]] && ! diskutil eject "$mount" >/dev/null; then
        echo "未能卸载 $mount，已保留临时目录。" >&2
        return 1
    fi
    if [[ -n "$mount" && -d "$mount" ]]; then rmdir "$mount"; fi
    rm -rf -- "$work"
}
trap cleanup EXIT

# 保留 Xcode 缓存中的临时签名产物，打包只操作副本。
mkdir "$stage"
app="$stage/$name.app"
ditto ".build/Build/Products/Release/$name.app" "$app"
# 自签名证书没有 Apple Team ID。仅为自签名副本关闭动态库验证，工程权限和归档保持不变。
entitlements="$work/local.entitlements"
codesign -d --entitlements - --xml "$app" > "$entitlements" 2>/dev/null
plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool YES "$entitlements"
# Xcode 的嵌入签名只覆盖框架。由内到外签署副本，保留下载服务自己的权限。
framework="$app/Contents/Frameworks/Sparkle.framework"
sparkle="$framework/Versions/B"
sign=(codesign --force --sign "$identity" --options runtime --timestamp=none)
if [[ $mode == distribution ]]; then sign+=(--keychain "$keychain"); fi
"${sign[@]}" "$sparkle/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
"${sign[@]}" "$sparkle/Autoupdate"
"${sign[@]}" "$sparkle/Updater.app"
"${sign[@]}" "$framework"
"${sign[@]}" --preserve-metadata=identifier --entitlements "$entitlements" "$app"
./script/verify-app.sh "$app" "$identity"
ln -s /Applications "$stage/Applications"

# 在系统临时目录预建空挂载点，避免依赖外置工作卷上自动创建的目录。
mount=$(mktemp -d "${TMPDIR:-/tmp}/CaCrFrameIsle.mount.XXXXXXXX")
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format UDZO --volumeName "$name" "$stage" "$work/$dmg"
else
    hdiutil create -srcfolder "$stage" -volname "$name" -format UDZO "$work/$dmg"
fi
if [[ $mode == distribution ]]; then
    codesign --sign "$identity" --keychain "$keychain" --timestamp=none "$work/$dmg"
    codesign --verify --strict -R="certificate leaf = H\"$identity\"" "$work/$dmg"
fi
if diskutil image create from --help >/dev/null 2>&1; then
    hdiutil verify "$work/$dmg" >/dev/null
    diskutil image attach --readOnly --nobrowse --mountPoint "$mount" "$work/$dmg"
else
    hdiutil attach -readonly -nobrowse -noautoopen -verify -mountpoint "$mount" "$work/$dmg"
fi
mounted=true
[[ "$(readlink "$mount/Applications")" == /Applications ]] || { echo '缺少应用程序快捷方式。' >&2; exit 1; }
./script/verify-app.sh "$mount/$name.app" "$identity"
./script/verify-release.sh "$mount/$name.app"
(cd "$work" && shasum -a 256 "$dmg" > "$dmg.sha256")
mv -f "$work/$dmg" "$work/$dmg.sha256" dist/
echo "已生成 dist/$dmg 和 dist/$dmg.sha256"

if [[ "$mode" == install ]]; then
    ./script/install.sh "$mount/$name.app"
fi
