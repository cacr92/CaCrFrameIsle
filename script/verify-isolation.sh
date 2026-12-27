#!/bin/bash
# 不运行 Xcode，通过替身检查所有测试入口能否在调度失败时安全停止。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
stub=$(mktemp -d "$PWD/.build/dispatch.XXXXXXXX")
trap 'rm -rf -- "$stub"' EXIT
export LOG="$stub/commands"
cat > "$stub/macos-test-vm" <<'STUB'
#!/bin/bash
printf '%s\n' "$@" > "$LOG"
exit 41
STUB
cat > "$stub/xcodebuild" <<'STUB'
#!/bin/bash
echo "拒绝在宿主机调用 xcodebuild test" >&2
exit 42
STUB
chmod +x "$stub/macos-test-vm" "$stub/xcodebuild"
export PATH="$stub:$PATH"
unset MACOS_TEST_PROJECT MACOS_TEST_RESULTS GITHUB_ACTIONS RUNNER_ENVIRONMENT
for mode in unit ui test asan tsan test-all; do
    status=0
    ./script/check.sh "$mode" || status=$?
    [[ $status == 41 ]] || { echo "$mode 没有传回调度错误，退出码为 $status" >&2; exit 1; }
    grep -qx cacrframeisle "$LOG"
    grep -qx script/check.sh "$LOG"
    grep -qx "CaCrFrameIsleTests/ViewerTests.swift" "$LOG"
    grep -Fxq 'Config/Sparkle/Package.swift' "$LOG"
    grep -Fxq 'dist/dependencies/Sparkle.zip' "$LOG"
    grep -qx "Fixtures/01-photo.png" "$LOG"
    grep -qx "Fixtures/02-video.mp4" "$LOG"
    [[ $(tail -1 "$LOG") == "$mode" ]]
done
status=0
MACOS_TEST_PROJECT=cacrframeisle MACOS_TEST_RESULTS="$stub/results" ./script/check.sh test 2>"$stub/error" || status=$?
if [[ $status != 2 ]] || ! grep -q '拒绝' "$stub/error"; then
    echo '伪造客户机环境未被拦截' >&2
    exit 1
fi
# 即使跳过 Makefile，Xcode 的测试目标也必须先拒绝普通工作区。
/usr/bin/ruby -ryaml -e '
  step = YAML.load_file("project.yml").fetch("targets").fetch("CaCrFrameIsleTests").fetch("preBuildScripts").first
  puts step.fetch("script")
' > "$stub/guard.sh"
status=0
SRCROOT="$PWD" /bin/bash "$stub/guard.sh" >"$stub/guard.log" 2>&1 || status=$?
if [[ $status != 2 ]] || ! grep -q '共享测试机' "$stub/guard.log"; then
    echo '直接运行 Xcode 测试未被拦截' >&2
    exit 1
fi
echo "全部测试入口已验证，调度失败不会退回本机。"
