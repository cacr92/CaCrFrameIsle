#!/usr/bin/env bash
# 只编译临时样本，不运行应用，也不访问用户的文件。
set -euo pipefail
cd "$(dirname "$0")/.."
# 与共享测试机一样从 /tmp 进入，覆盖系统路径别名和自建符号链接。
tmp=$(mktemp -d /tmp/CaCrFrameIsle.release-check.XXXXXXXX)
trap 'rm -r -- "$tmp"' EXIT
mkdir -p "$tmp/含 空格/CaCrFrameIsle"
ln -s "$tmp/含 空格" "$tmp/源码 链接"
source_dir="$tmp/源码 链接/CaCrFrameIsle"
derived="$tmp/Derived Sources"
cat > "$source_dir/Model.swift" <<'SWIFT'
import Foundation
@objc(Exposed) final class Exposed: NSObject {}
public struct PublicType {}
struct Picker<Value> {}
struct Model {
    enum Picker { case local }
    static let label = "Model.Picker"
}
SWIFT
cat > "$source_dir/Entry.swift" <<'SWIFT'
@main
struct Entry {
    static func main() {
        _ = Model.Picker.local
        _ = Picker<Int>()
    }
}
SWIFT
inputs=("$source_dir/Model.swift" "$source_dir/Entry.swift")
shasum -a 256 "${inputs[@]}" > "$tmp/input.sha256"
CONFIGURATION=Debug DERIVED_FILE_DIR="$derived" ./script/prepare-release.sh
[[ ! -e "$derived" ]]
# 读取工程实际生效的设置，在临时目录执行同一个构建阶段。
settings=(-project CaCrFrameIsle.xcodeproj -scheme CaCrFrameIsle -destination generic/platform=macOS
    -derivedDataPath "$tmp/settings" -showBuildSettings -json)
xcodebuild "${settings[@]}" -configuration Debug | jq -e '
    .[0].buildSettings | .SWIFT_OPTIMIZATION_LEVEL == "-Onone" and .ENABLE_TESTABILITY == "YES" and
    (.SWIFT_ACTIVE_COMPILATION_CONDITIONS | contains("DEBUG")) and
    (.EXCLUDED_SOURCE_FILE_NAMES | contains("ReleaseInputs.swift")) and
    (.OTHER_SWIFT_FLAGS // "" | contains("-vfsoverlay") | not)
' >/dev/null
xcodebuild "${settings[@]}" -configuration Release > "$tmp/release.json"
fixture_settings=()
while IFS= read -r setting; do
    fixture_settings+=("$setting")
done < <(jq -r '.[0].buildSettings | to_entries[] |
    select(.key | test("^(SWIFT_|ENABLE_|STRIP_|DEAD_CODE_STRIPPING|COMPRESS_PNG_FILES|ASSETCATALOG_COMPILER_OPTIMIZATION|OTHER_SWIFT_FLAGS|DEBUG_INFORMATION_FORMAT)")) |
    "\(.key)=\(.value)"' "$tmp/release.json")
generate_fixture() {
    env "${fixture_settings[@]}" CONFIGURATION=Release SRCROOT="$tmp/源码 链接" DERIVED_FILE_DIR="$derived" \
        "$@" ./script/prepare-release.sh
}
if generate_fixture SWIFT_OPTIMIZATION_LEVEL=-Onone > "$tmp/override.log" 2>&1 ||
    ! grep -q 'Release 生效设置' "$tmp/override.log"; then
    echo 'Release 未拒绝优化级别覆盖。' >&2
    exit 1
fi
generate_fixture
copies="$derived/ReleaseSources"
grep -Fq 'typealias Model = T' "$copies"/*.swift
grep -Fq 'typealias Picker = T' "$copies"/*.swift
grep -Fq 'static let label = "Model.Picker"' "$copies"/*.swift
if grep -E 'typealias (Exposed|PublicType|Entry) =' "$copies"/*.swift; then exit 1; fi
# 原始样本本身也能编译。显式引用新类型名，保证编译器经链接路径和真实路径都能读到副本。
model=$(sed -nE 's/^typealias Model = (T[0-9a-f]{16}); .*/\1/p' "$copies"/*.swift)
[[ -n "$model" ]]
echo "private typealias CheckOverlay = $model" > "$tmp/CheckOverlay.swift"
compile=(xcrun swiftc -swift-version 6 -typecheck -warnings-as-errors -parse-as-library
    -vfsoverlay "$copies/overlay.json" "$tmp/CheckOverlay.swift" "$derived/ReleaseInputs.swift")
"${compile[@]}" "${inputs[@]}"
"${compile[@]}" "$(cd "$source_dir" && pwd -P)/"*.swift
if "${compile[@]}" "${inputs[@]}" -D DEBUG >"$tmp/flags.log" 2>&1 || ! grep -q 'Release 不能启用 DEBUG' "$tmp/flags.log"; then
    echo 'Release 未拒绝 DEBUG 编译条件。' >&2
    exit 1
fi
shasum -a 256 -c --quiet "$tmp/input.sha256"
cp "$derived/ReleaseInputs.swift" "$tmp/original"
printf '\nprivate struct Added {}\n' >> "$source_dir/Model.swift"
"$copies/prepare" "$source_dir" "$derived"
if cmp -s "$derived/ReleaseInputs.swift" "$tmp/original"; then
    echo '新增类型未更新 Release 编译输入。' >&2
    exit 1
fi
printf 'struct Invalid {\n' > "$source_dir/Invalid.swift"
if "$copies/prepare" "$source_dir" "$derived" >"$tmp/invalid.log" 2>&1 ||
    ! grep -q '无法无损解析' "$tmp/invalid.log"; then
    echo '无效的 Swift 源码未中断 Release 生成。' >&2
    exit 1
fi
echo 'Release 混淆样本、增量摘要与 Debug 隔离检查通过。'
