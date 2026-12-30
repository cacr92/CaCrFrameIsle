#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=CaCrFrameIsle
mode=${1:-test}
hosted=NO
reports="$PWD/.build/reports"
# 界面自动化可能切换用户输入法。只允许进程内控件测试和专用样本。
if [[ -e project.yml ]] && { grep -En 'bundle\.ui-testing|\.xctest/(XCUI|UITest)' project.yml "$name.xcodeproj/project.pbxproj" ||
   grep -rEn --include='*.swift' 'XCUI(Application|Element|Device|Automation)|\.type(Key|Text)\(|CGEvent|AXIsProcessTrusted|addGlobalMonitorForEvents|requestAccess\(|CGRequestScreenCaptureAccess|NSPasteboard|SCShareableContent|requestAuthorization\(' "${name}Tests"; }; then
    echo '请使用进程内视图和测试样本，禁止模拟输入、操作剪贴板或请求系统权限。' >&2
    exit 1
fi

case "$mode" in
    project|debug|analyze|release) ;;
    unit|ui|test|tsan|asan|ubsan|malloc|test-all|profile|profile-compare|profile-time|profile-allocations|profile-leaks|profile-guard|profile-zombies)
        # Swift Testing 的 TEST_HOST 会启动应用，所有测试模式共用同一个隔离入口。
        if [[ -n ${MACOS_TEST_PROJECT:-} || -n ${MACOS_TEST_RESULTS:-} || -n ${MACOS_TEST_RUNNER:-} ]]; then
            if [[ ${MACOS_TEST_PROJECT:-} != cacrframeisle || ${MACOS_TEST_RUNNER:-} != macos-test-runner ||
                ! $(/usr/sbin/sysctl -n hw.model) =~ ^VirtualMac[0-9]+,[0-9]+$ ||
                ! $(pwd -P) =~ ^/private/tmp/macos-tests\.cacrframeisle\.[a-zA-Z0-9]+$ ||
                ${MACOS_TEST_RESULTS:-} != "$PWD/results" ]]; then
                echo '拒绝在共享测试机的独立任务目录之外执行测试。' >&2
                exit 2
            fi
            reports=$MACOS_TEST_RESULTS
            export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            shasum -a 256 -c tests.sha256
            if [[ ! -d compiled ]]; then tar -xzf tests.tgz; fi
        elif [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted &&
            $(/usr/sbin/sysctl -n hw.model) =~ ^VirtualMac[0-9]+,[0-9]+$ ]]; then
            # 版本工作流已有独立的 macOS 桌面，无需嵌套虚拟机。
            [[ $mode != profile* ]] || { echo '专项检查仅在共享测试机执行。' >&2; exit 2; }
            hosted=YES
        else
            if cacr-build active; then
                echo '请先释放宿主机构建锁，再提交虚拟机验收。' >&2
                exit 2
            fi
            package=$(cacr-build run --wait 10800 -- ./script/prepare-tests.sh "$mode")
            [[ -n "$package" && -d "$package" ]] || exit 2
            # 包含播放运行库的验收包可能超出单次传输上限。仍在共享排队锁内上传和校验。
            runner=(macos-test-vm)
            if [[ $(stat -f %z "$package/tests.tgz") -gt 33554432 ]]; then
                runner=(/usr/bin/python3 -I "$PWD/script/transfer-tests.py")
            fi
            cd "$package"
            shasum -a 256 -c tests.sha256
            exec "${runner[@]}" run --project cacrframeisle --script script/check.sh \
                --output "$(dirname "$package")/reports" --input script/verify-tests.jq \
                --input script/diagnostics.py --input script/profile.py --input tests.tgz --input tests.sha256 -- "$mode"
        fi
        if [[ $mode == test-all || $mode == profile ]]; then
            status=0
            suites=(unit ui test asan tsan ubsan malloc)
            if [[ $mode == profile ]]; then suites=(profile-{compare,time,allocations,leaks,guard,zombies}); fi
            for suite in "${suites[@]}"; do
                ./script/check.sh "$suite" || status=1
            done
            exit "$status"
        fi
        ;;
    *) echo '未知检查模式。' >&2; exit 2 ;;
esac
mkdir -p "$reports"
options=(-project "$name.xcodeproj" -scheme "$name" -derivedDataPath "$PWD/.build")
if [[ ${hosted:-} == YES ]]; then options+=(FRAMEISLE_GITHUB_HOSTED=YES); fi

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
    local code=0
    xcodebuild "${options[@]}" "$@" >"$reports/$mode.log" 2>&1 || code=$?
    if [[ $code != 0 ]]; then
        tail -n 100 "$reports/$mode.log" >&2
        return "$code"
    fi
}

check_build() {
    local executables="$PWD/.build/Build/Products/$1/$name.app/Contents/MacOS"
    run_build -configuration "$1" -destination "$2" build
    if grep -Ei '(^|[[:space:]])(warning|error):' "$reports/$mode.log"; then
        echo "$1 构建出现警告或错误，请检查 $reports/$mode.log。" >&2
        return 1
    fi
    # Debug 的应用实现通常位于 .debug.dylib。两种普通构建都不能带上测试子类及其注册入口。
    if LC_ALL=C grep -alE 'FrameIsleTestApplication|_registerApplicationWithUIIntelligence' "$executables/$name"*; then
        echo "$1 构建含有隔离测试专用的应用入口。" >&2
        return 1
    fi
}

check_analysis() (
    local result="$reports/analyze.xcresult" objects source
    # 增量 ScanDependencies 可能把上次已修复的警告带入本轮 xcresult。只隔离中间文件。
    objects=$(mktemp -d "$PWD/.build/analysis.XXXXXXXX")
    trap 'rm -rf -- "$objects"' EXIT
    rm -rf -- "$result"
    rm -f -- "$reports/analyze.json"
    run_build -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
        -resultBundlePath "$result" OBJROOT="$objects" CLANG_ANALYZER_MODE=deep analyze
    xcrun xcresulttool get build-results --path "$result" > "$reports/analyze.json"
    for source in "$name"/Playback/*.m; do
        grep '^Analyze ' "$reports/analyze.log" | grep -F " /" | grep -F "/$source " >/dev/null || {
            echo "未分析 $source，请核对本轮编译输入。" >&2
            return 1
        }
    done
    if grep -Ei '(^|[[:space:]])(warning|error):' "$reports/analyze.log" ||
        ! jq -e '.errorCount == 0 and .warningCount == 0 and .analyzerWarningCount == 0' \
            "$reports/analyze.json" >/dev/null; then
        echo '静态分析发现问题，请查看本轮 analyze.log 和 analyze.json。' >&2
        return 1
    fi
)

check_release() {
    local app="$PWD/.build/Build/Products/Release/$name.app"
    check_build Release 'generic/platform=macOS'
    # 无源码变化时可以跳过编译，但每次都必须执行发布配置检查和混淆生成。
    if ! grep -q '^Release 已生成 ' "$reports/release.log" || ! awk '
        /\/swiftc / && / -module-name CaCrFrameIsle / {
            if (!/ -no-serialize-debugging-options( |$)/ ||
                / -(serialize-debugging-options|profile-coverage-mapping|profile-generate|enable-actor-data-race-checks|sanitize=[^ ]+)( |$)/) exit 1
        }
    ' "$reports/release.log"; then
        echo 'Release 生成阶段缺失或 Swift 编译参数含调试序列化、覆盖率插桩，请检查构建日志。' >&2
        return 1
    fi
    ./script/verify-app.sh "$app"
    ./script/verify-release.sh "$app"
    ./script/update.sh sample
}

case "$mode" in
    project) check_project; exit 0 ;;
    analyze) check_analysis; exit 0 ;;
    debug) check_build Debug "platform=macOS,arch=$(uname -m)"; exit 0 ;;
    release) check_release; exit 0 ;;
esac

result="$reports/$mode.xcresult"
rm -rf -- "$result"
plan="$reports/$mode-plan.json"
cases="$reports/$mode-cases.json"
rm -f -- "$reports/$mode.json" "$plan" "$cases"
rm -f -- "$reports/$mode-diagnostics.json"
if [[ "$mode" == test ]]; then rm -f -- "$reports/coverage.json"; fi
status=0
record_failure() {
    if [[ $status == 0 ]]; then status=1; fi
}
if [[ $hosted == YES ]]; then
    echo "本轮托管测试 $mode"
    action="test"
    options+=(-configuration Debug "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) FRAMEISLE_TEST_HOST")
    case "$mode" in
        asan) options+=(-enableAddressSanitizer YES) ;;
        # TSan 运行库和调试动态库启动器都会添加 @executable_path，仅此模式直接链接应用。
        tsan) options+=(-enableThreadSanitizer YES ENABLE_DEBUG_DYLIB=NO) ;;
        ubsan) options+=(-enableUndefinedBehaviorSanitizer YES) ;;
    esac
else
    action=test-without-building
    variant="test"
    if [[ $mode == asan || $mode == tsan || $mode == ubsan ]]; then variant=$mode; fi
    manifest="$PWD/compiled/$variant/tests.xctestrun"
    if [[ $mode == profile-* ]]; then
        /usr/bin/python3 -I script/profile.py prepare "$mode"
        manifest="$PWD/compiled/test/$mode.xctestrun"
    fi
    options=(-xctestrun "$manifest")
fi
# 只给本次测试宿主传递分配器开关，编译器、普通测试和消毒器不继承。
if [[ $mode == malloc ]]; then
    export TEST_RUNNER_MallocScribble=1 TEST_RUNNER_MallocGuardEdges=1
fi
# 两种运行环境和事后枚举使用完全相同的目标范围。
options+=(-destination "platform=macOS,arch=$(uname -m)" -parallel-testing-enabled NO -enableCodeCoverage YES)
options+=(-test-timeouts-enabled YES -default-test-execution-time-allowance 180 -maximum-test-execution-time-allowance 300)
case "$mode" in
    unit) options+=(-only-testing:"${name}Tests" -skip-testing:"${name}Tests/ViewerTests") ;;
    ui) options+=(-only-testing:"${name}Tests/ViewerTests") ;;
    profile-*) options+=(-only-testing:"${name}Tests/ViewerTests/profileChapterPlayback()") ;;
    *) options+=(-only-testing:"${name}Tests") ;;
esac
if [[ $mode == profile-* ]]; then
    /usr/bin/python3 -I script/profile.py run "$mode" "${options[@]}" -resultBundlePath "$result" "$action" || status=$?
else
    run_build -resultBundlePath "$result" "$action" || status=$?
fi
if grep -E '✘ (Suite|Test)|Restarting after unexpected exit' "$reports/$mode.log"; then
    echo 'Swift Testing 报告了失败或意外重启，请检查本轮日志。' >&2
    record_failure
fi
# 测试失败仍可能生成有效结果。独立导出用例树及摘要，保留原始失败状态。
if [[ ! -d "$result" ]]; then
    echo "$mode 没有生成本轮 xcresult。" >&2
    record_failure
    exit "$status"
fi
if ! xcrun xcresulttool get test-results tests --path "$result" > "$cases"; then
    rm -f -- "$cases"
    record_failure
fi
if ! xcrun xcresulttool get test-results summary --path "$result" > "$reports/$mode.json"; then
    record_failure
fi
printf '\n===== FrameIsle enumeration =====\n' >>"$reports/$mode.log"
if ! xcodebuild "${options[@]}" test-without-building -enumerate-tests -test-enumeration-style flat \
    -test-enumeration-format json -test-enumeration-output-path "$plan" >>"$reports/$mode.log" 2>&1; then
    tail -n 30 "$reports/$mode.log" >&2
    record_failure
fi
if ! /usr/bin/python3 -I script/diagnostics.py "$reports" "$mode"; then
    record_failure
fi
if ! jq -ne --arg mode "$mode" --arg bundle "${name}Tests" --slurpfile plan "$plan" --slurpfile summary "$reports/$mode.json" \
    --slurpfile results "$cases" -f script/verify-tests.jq; then
    record_failure
fi
if [[ $status != 0 ]]; then exit "$status"; fi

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

# 原样保留执行和枚举两次启动的输出。即使用例全部通过，也要检查宿主启动和图片解码。
if grep -nE 'com\.apple\.linkd\.autoShortcut|kCGImageSourceThumbnailMaxPixelSize: .*larger than image-dimension' \
    "$reports/$mode.log"; then
    echo "$mode 出现自动快捷指令连接或 ImageIO 缩略图尺寸错误，请检查完整日志。" >&2
    exit 1
fi

# 用构建结果核对诊断，另查未计入 xcresult 的元数据警告。
if grep -Ei 'appintentsmetadataprocessor.*warning:' "$reports/$mode.log" ||
    { [[ $hosted == YES ]] && ! xcrun xcresulttool get build-results --path "$result" |
        jq -e '.errorCount == 0 and .warningCount == 0 and .analyzerWarningCount == 0' >/dev/null; }; then
    echo "$mode 测试构建未通过零警告检查，请查看本轮日志和 xcresult。" >&2
    exit 1
fi
