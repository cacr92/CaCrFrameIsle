#!/usr/bin/env bash
# 仅在宿主机构建测试宿主。在 stdout 返回一个已校验的验收包目录。
set -euo pipefail
cd "$(dirname "$0")/.."
cacr-build active
[[ "$TMPDIR" == /Volumes/data/CaCrBuild/tmp/* ]] || exit 2
exec 3>&1 1>&2
case "${1:-}" in
    test-all) variants=(test asan tsan ubsan) ;;
    unit|ui|test|malloc|profile|profile-*) variants=(test) ;;
    asan|tsan|ubsan) variants=("$1") ;;
    *) exit 2 ;;
esac
name=CaCrFrameIsle
work="$TMPDIR/$name"
package="$TMPDIR/inputs"
mkdir -p "$work" "$package/script" "$TMPDIR/compiled"
./script/prepare-sparkle.sh

git ls-files -z --cached --others --exclude-standard -- "$name" "${name}Tests" Config Fixtures \
    "$name.xcodeproj/project.pbxproj" "$name.xcodeproj/xcshareddata" \
    "$name.xcodeproj/project.xcworkspace/contents.xcworkspacedata" |
    COPYFILE_DISABLE=1 tar --null -cf - -T - | tar -xf - -C "$work"
mkdir -p "$work/dist/dependencies"
# 对同一工作树复用校验过的原始库，构建和重签名只操作本次冻结的副本。
if [[ ${CACR_SWIFT_DERIVED_DATA:-} == "${TMPDIR%/tmp/*}"/trees/* ]]; then
    cache="$CACR_SWIFT_DERIVED_DATA/Build/FrameIsle-MPV"
    "$work/Config/MPV/prepare.sh" "$cache"
    export FRAMEISLE_MPV_LIBS="$cache"
fi
"$work/Config/MPV/prepare.sh" "$work/dist/dependencies/MPV"
cp dist/dependencies/Sparkle.zip "$work/Config/Sparkle/"
cp script/check.sh script/verify-tests.jq script/diagnostics.py script/profile.py "$package/script/"
cd "$work"
for variant in "${variants[@]}"; do
    derived="$TMPDIR/derived-$variant"
    product="$TMPDIR/compiled/$variant"
    report="$TMPDIR/build-$variant"
    options=(-project "$name.xcodeproj" -scheme "$name" -configuration Debug
        -derivedDataPath "$derived" -destination "platform=macOS,arch=$(uname -m)"
        -jobs "$CARGO_BUILD_JOBS" -enableCodeCoverage YES FRAMEISLE_BUILD_ONLY=YES
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) FRAMEISLE_TEST_HOST")
    case "$variant" in
        asan) options+=(-enableAddressSanitizer YES) ;;
        tsan) options+=(-enableThreadSanitizer YES ENABLE_DEBUG_DYLIB=NO) ;;
        ubsan) options+=(-enableUndefinedBehaviorSanitizer YES) ;;
    esac
    if ! xcodebuild "${options[@]}" -resultBundlePath "$report.xcresult" build-for-testing >"$report.log" 2>&1; then
        tail -n 55 "$report.log"
        exit 1
    fi
    if grep -Ei '(^|[[:space:]])(warning|error):' "$report.log" ||
        ! xcrun xcresulttool get build-results --path "$report.xcresult" |
            jq -e '.errorCount == 0 and .warningCount == 0 and .analyzerWarningCount == 0' >/dev/null; then
        echo "$variant 测试构建未通过零警告检查" >&2
        exit 1
    fi
    root="$derived/Build/Products"
    runs=("$root"/*.xctestrun)
    [[ ${#runs[@]} == 1 && -s "${runs[0]}" ]]
    mkdir -p "$product/Debug"
    cp "${runs[0]}" "$product/tests.xctestrun"
    cp -R "$root/Debug/$name.app" "$product/Debug/"
    codesign --verify --strict "$product/Debug/$name.app"
    [[ -d "$product/Debug/$name.app/Contents/PlugIns/${name}Tests.xctest" ]]
done
cd "$package"
COPYFILE_DISABLE=1 tar -czf tests.tgz -C "$TMPDIR" compiled
shasum -a 256 script/check.sh script/verify-tests.jq script/diagnostics.py script/profile.py tests.tgz > tests.sha256
printf '%s\n' "$package" >&3
