#!/usr/bin/env bash
set -euo pipefail
app=${1:?需要 Release 应用路径}
binary="$app/Contents/MacOS/CaCrFrameIsle"

[[ -s "$app/Contents/Resources/Assets.car" ]] || { echo 'Release 缺少编译过的资源目录。' >&2; exit 1; }
unexpected=$(find "$app" \( -name '*.xctest' -o -name '*.dSYM' -o -name '*.swift' -o -name '*.debug.dylib' \
    -o -name '__preview.dylib' -o -name 'overlay.json' -o -name 'Fixtures' \) -print)
[[ -z "$unexpected" ]] || { echo "Release 包含构建或测试文件 · $unexpected" >&2; exit 1; }

for arch in arm64 x86_64; do
    symbols=$(xcrun nm -U -arch "$arch" "$binary")
    if grep -Evq '(__mh_execute_header|_main)$|^$' <<<"$symbols"; then
        echo "$arch 的 Release 仍含未剥离的符号。" >&2
        exit 1
    fi
    commands=$(xcrun otool -arch "$arch" -l "$binary")
    if grep -E '__DWARF|__llvm_(cov|prf)|libclang_rt|XCTest|Testing\.framework|\.debug\.dylib' <<<"$commands"; then
        echo "$arch 的 Release 含调试、测试或插桩内容。" >&2
        exit 1
    fi
    # 编译器会删除未使用的类型。检查实际留在运行时的名字和源文件标识，不依赖固定数量。
    names=$(xcrun strings -arch "$arch" "$binary")
    grep -Eq '^T[0-9a-f]{16}$' <<<"$names" || { echo "$arch 缺少混淆类型。" >&2; exit 1; }
    file_ids=$(grep -Eo 'CaCrFrameIsle/[^ /:]+\.swift' <<<"$names" || true)
    if [[ -z "$file_ids" ]] || grep -Ev '^CaCrFrameIsle/S[0-9a-f]{16}\.swift$' <<<"$file_ids"; then
        echo "$arch 的源文件标识未按 Release 配置混淆。" >&2
        exit 1
    fi
done
echo 'Release 已验证资源、符号剥离、类型名和源文件标识。'
