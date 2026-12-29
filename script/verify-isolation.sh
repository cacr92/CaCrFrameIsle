#!/bin/bash
# 不运行 Xcode，通过替身检查所有测试入口能否在调度失败时安全停止。
set -euo pipefail
cd "$(dirname "$0")/.."
stub=$(mktemp -d "${TMPDIR:-$PWD/.build}/dispatch.XXXXXXXX")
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
cat > "$stub/cacr-build" <<'STUB'
#!/bin/bash
set -eu
if [[ $1 == active ]]; then exit 1; fi
[[ "$1 $2 $3 $4 $5" == 'run --wait 10800 -- ./script/prepare-tests.sh' ]] || exit 50
echo "$6" > "$LOG.build"
if [[ ${REJECT_BUILD:-} == YES ]]; then exit 39; fi
cd "$(dirname "$LOG")"
mkdir -p inputs/script
touch inputs/script/{check.sh,verify-tests.jq} inputs/tests.tgz
(cd inputs && shasum -a 256 script/{check.sh,verify-tests.jq} tests.tgz > tests.sha256)
if [[ ${DAMAGE_PACKAGE:-} == YES ]]; then echo invalid >> inputs/tests.tgz; fi
echo "$PWD/inputs"
STUB
chmod +x "$stub/macos-test-vm" "$stub/xcodebuild" "$stub/cacr-build"
export PATH="$stub:$PATH"
unset MACOS_TEST_PROJECT MACOS_TEST_RUNNER MACOS_TEST_RESULTS GITHUB_ACTIONS RUNNER_ENVIRONMENT
for mode in unit ui test asan tsan test-all; do
    status=0
    ./script/check.sh "$mode" || status=$?
    [[ $status == 41 ]] || { echo "$mode 没有传回调度错误，退出码为 $status" >&2; exit 1; }
    [[ $(head -3 "$LOG" | paste -sd ' ' -) == "run --project cacrframeisle" ]]
    [[ $(grep -cx -- '--project' "$LOG") == 1 ]]
    grep -qx script/check.sh "$LOG"
    [[ $(cat "$LOG.build") == "$mode" ]]
    grep -Fxq 'tests.tgz' "$LOG"
    grep -Fxq 'tests.sha256' "$LOG"
    grep -Fxq 'script/verify-tests.jq' "$LOG"
    if grep -Eq '\.(swift|xcodeproj|zip)$|^Fixtures/' "$LOG"; then exit 1; fi
    [[ $(tail -1 "$LOG") == "$mode" ]]
done
rm -f "$LOG"
if REJECT_BUILD=YES ./script/check.sh unit > "$stub/build-error" 2>&1 || [[ -e "$LOG" ]]; then
    echo '构建失败后仍然调度了测试机' >&2
    exit 1
fi
if DAMAGE_PACKAGE=YES ./script/check.sh ui > "$stub/hash-error" 2>&1 || [[ -e "$LOG" ]]; then
    echo '没有在排队前拒绝损坏的验收包' >&2
    exit 1
fi
status=0
MACOS_TEST_RUNNER=macos-test-runner-2 ./script/check.sh test 2>"$stub/runner-error" || status=$?
if [[ $status != 2 ]] || ! grep -q '拒绝' "$stub/runner-error"; then
    echo '来自配方工作机的运行环境未被拦截' >&2
    exit 1
fi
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
