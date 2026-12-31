#!/usr/bin/env bash
# 本机核对当前工具链。GitHub 托管机按镜像的版本别名选择，不改变系统的 xcode-select。
set -euo pipefail
xcode=27.3
build=27C47
swift=6.4.4
sdk=27.3
sdk_build=26C57

expect() {
    if [[ "$2" != "$3" ]]; then
        printf '%s 不匹配，要求 %s，实际为 %s。\n' "$1" "$2" "$3" >&2
        exit 1
    fi
    printf '%s %s\n' "$1" "$3"
}

expect 架构 arm64 "$(uname -m)"
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    export DEVELOPER_DIR="/Applications/Xcode_${xcode}.app/Contents/Developer"
    [[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]] || {
        echo "托管镜像缺少 Xcode $xcode ($build)，停止构建。" >&2
        exit 1
    }
fi

expect 工具链 "$(printf 'Xcode %s\nBuild version %s' "$xcode" "$build")" "$(xcodebuild -version)"
compiler=$(xcrun swiftc -version 2>&1)
expect 'Apple Swift' "$swift" "$(awk -F 'Apple Swift version ' 'NF == 2 {print $2}' <<< "$compiler" | cut -d ' ' -f 1)"
expect 'macOS SDK' "$sdk" "$(xcrun --sdk macosx --show-sdk-version)"
expect 'SDK 构建号' "$sdk_build" "$(xcrun --sdk macosx --show-sdk-build-version)"

if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf 'DEVELOPER_DIR=%s\n' "$DEVELOPER_DIR" >> "${GITHUB_ENV:?缺少 GitHub 环境文件}"
fi
