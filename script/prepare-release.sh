#!/usr/bin/env bash
set -euo pipefail
[[ ${CONFIGURATION:-} == Release ]] || exit 0

# 同时检查生效值，避免命令行或外部 xcconfig 悄悄覆盖发布设置。
if [[ ${ARCHS:-} != arm64 || ${SWIFT_OPTIMIZATION_LEVEL:-} != -Osize || ${SWIFT_COMPILATION_MODE:-} != wholemodule ||
      ${DEAD_CODE_STRIPPING:-} != YES || ${STRIP_INSTALLED_PRODUCT:-} != YES ||
      ${ASSETCATALOG_COMPILER_OPTIMIZATION:-} != space || ${COMPRESS_PNG_FILES:-} != YES ||
      ${STRIP_PNG_TEXT:-} != YES || ${OTHER_SWIFT_FLAGS:-} != *-vfsoverlay* ||
      ${ENABLE_TESTABILITY:-} != NO || ${ENABLE_DEBUG_DYLIB:-} != NO ||
      ${ENABLE_NS_ASSERTIONS:-} != NO || ${ENABLE_CODE_COVERAGE:-} != NO ||
      -n ${SWIFT_ACTIVE_COMPILATION_CONDITIONS:-} || -n ${DEBUG_INFORMATION_FORMAT:-} ]]; then
    echo 'error: Release 生效设置与 Config/Release.xcconfig 不符，请检查构建参数和外部配置。' >&2
    exit 1
fi

# 自定义 Swift 参数也不能重新打开覆盖率映射或调试选项序列化。
if [[ ${CLANG_COVERAGE_MAPPING:-} != NO || ${SWIFT_SERIALIZE_DEBUGGING_OPTIONS:-} != NO ||
      ${OTHER_SWIFT_FLAGS:-} =~ (^|[[:space:]])-(serialize-debugging-options|profile-coverage-mapping|profile-generate)($|[[:space:]]) ]]; then
    echo 'error: Release 要求 CLANG_COVERAGE_MAPPING 和 SWIFT_SERIALIZE_DEBUGGING_OPTIONS 均为 NO，请检查覆盖设置和 Swift 参数。' >&2
    exit 1
fi

output="${DERIVED_FILE_DIR:?}/ReleaseSources"
host="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host"
mkdir -p "$output"
xcrun swiftc -swift-version 6 -warnings-as-errors -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" \
    "$(dirname "$0")/ReleaseSources.swift" -o "$output/prepare"
"$output/prepare" "$SRCROOT/CaCrFrameIsle" "$DERIVED_FILE_DIR"
