#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=CaCrFrameIsle
mode=${1:-test}
reports="$PWD/.build/reports"
mkdir -p "$reports"
options=(-project "$name.xcodeproj" -scheme "$name" -derivedDataPath "$PWD/.build")

# 界面自动化可能切换用户输入法。只允许进程内控件测试和专用样本。
if grep -En 'bundle\.ui-testing|\.xctest/(XCUI|UITest)' project.yml "$name.xcodeproj/project.pbxproj" ||
   grep -rEn --include='*.swift' 'XCUI(Application|Element|Device|Automation)|\.type(Key|Text)\(|CGEvent|AXIsProcessTrusted|addGlobalMonitorForEvents|requestAccess\(|CGRequestScreenCaptureAccess|NSPasteboard|SCShareableContent|requestAuthorization\(' "${name}Tests"; then
    echo '请使用进程内视图和测试样本，禁止模拟输入、操作剪贴板或请求系统权限。' >&2
    exit 1
fi

check_project() {
    local copy
    copy=$(mktemp -d "$PWD/.build/project.XXXXXXXX")
    trap 'rm -rf -- "$copy"' EXIT
    ./script/version.sh >/dev/null
    cp -R project.yml Config "$name" "${name}Tests" Fixtures "$copy/"
    (cd "$copy" && xcodegen generate --quiet)
    for file in project.pbxproj "xcshareddata/xcschemes/$name.xcscheme"; do
        diff -u "$name.xcodeproj/$file" "$copy/$name.xcodeproj/$file" || {
            echo 'Xcode 工程与 project.yml 不一致，请运行 make generate。' >&2
            exit 1
        }
    done
    rm -rf -- "$copy"
    trap - EXIT
}

run_build() {
    if ! xcodebuild "${options[@]}" "$@" >"$reports/$mode.log" 2>&1; then
        tail -n 100 "$reports/$mode.log" >&2
        return 1
    fi
}

check_release() {
    run_build -configuration Release -destination 'generic/platform=macOS' build
    ./script/verify-app.sh "$PWD/.build/Build/Products/Release/$name.app"
}

case "$mode" in
    project) check_project; exit 0 ;;
    release) check_release; exit 0 ;;
    unit) options+=(-only-testing:"${name}Tests" -skip-testing:"${name}Tests/ViewerTests") ;;
    ui) options+=(-only-testing:"${name}Tests/ViewerTests") ;;
    asan) options+=(-only-testing:"${name}Tests" -enableAddressSanitizer YES) ;;
    tsan) options+=(-only-testing:"${name}Tests" -enableThreadSanitizer YES) ;;
    test) options+=(-only-testing:"${name}Tests" -enableCodeCoverage YES) ;;
    *) echo '请选择 project、unit、ui、test、asan、tsan 或 release。' >&2; exit 2 ;;
esac

result="$reports/$mode.xcresult"
rm -rf -- "$result"
plan="$reports/$mode-plan.json"
cases="$reports/$mode-cases.json"
rm -f -- "$reports/$mode.json" "$plan" "$cases"
if [[ "$mode" == test ]]; then rm -f -- "$reports/coverage.json"; fi
options+=(-configuration Debug -destination "platform=macOS,arch=$(uname -m)" -parallel-testing-enabled NO)
run_build -resultBundlePath "$result" test
if grep -E '✘ (Suite|Test)|Restarting after unexpected exit' "$reports/$mode.log"; then
    echo 'Swift Testing 报告了失败或意外重启，请检查本轮日志。' >&2
    exit 1
fi
xcrun xcresulttool get test-results summary --path "$result" > "$reports/$mode.json"
xcrun xcresulttool get test-results tests --path "$result" > "$cases"
if ! xcodebuild "${options[@]}" test-without-building -enumerate-tests -test-enumeration-style flat \
    -test-enumeration-format json -test-enumeration-output-path "$plan" >>"$reports/$mode.log" 2>&1; then
    tail -n 30 "$reports/$mode.log" >&2
    exit 1
fi
jq -ne --arg mode "$mode" --arg bundle "${name}Tests" --slurpfile plan "$plan" --slurpfile summary "$reports/$mode.json" \
    --slurpfile results "$cases" -f script/verify-tests.jq

if [[ "$mode" == test ]]; then
    xcrun xccov view --report --json "$result" > "$reports/coverage.json"
    jq -e --arg app "$name.app" '
        .targets[] | select(.name == $app) |
        {name,coveredLines,executableLines,lineCoverage},
        (.executableLines > 0 and .lineCoverage >= 0.80)
    ' "$reports/coverage.json" || {
        echo '缺少覆盖率数据或应用行覆盖率低于 80%。' >&2
        exit 1
    }
fi
