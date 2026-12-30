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
touch inputs/script/{check.sh,verify-tests.jq,diagnostics.py,profile.py} inputs/tests.tgz
if [[ ${LARGE_PACKAGE:-} == YES ]]; then
    /usr/bin/python3 -I -c 'open("inputs/tests.tgz", "wb").truncate(33554433)'
fi
(cd inputs && shasum -a 256 script/{check.sh,verify-tests.jq,diagnostics.py,profile.py} tests.tgz > tests.sha256)
if [[ ${DAMAGE_PACKAGE:-} == YES ]]; then echo invalid >> inputs/tests.tgz; fi
echo "$PWD/inputs"
STUB
chmod +x "$stub/macos-test-vm" "$stub/xcodebuild" "$stub/cacr-build"
export PATH="$stub:$PATH"
unset MACOS_TEST_PROJECT MACOS_TEST_RUNNER MACOS_TEST_RESULTS GITHUB_ACTIONS RUNNER_ENVIRONMENT
# 只展开聚合入口，避免静态检查实际递归执行构建。测试阶段必须在锁外。
make -n check MAKE=check-step > "$stub/steps"
diff -u - "$stub/steps" <<'STEPS'
cacr-build run -- check-step lint
cacr-build run -- check-step debug
cacr-build run -- check-step analyze
check-step test
cacr-build run -- check-step release
STEPS
make -n quality MAKE=check-step > "$stub/quality"
sed 's/^check-step test$/check-step test-all/' "$stub/steps" | diff -u - "$stub/quality"
for mode in unit ui test asan tsan ubsan malloc test-all profile profile-{compare,time,allocations,leaks,guard,zombies}; do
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
    grep -Fxq 'script/diagnostics.py' "$LOG"
    grep -Fxq 'script/profile.py' "$LOG"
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
# 直接调用专项脚本也不能只凭环境变量操作宿主进程。
if MACOS_TEST_PROJECT=cacrframeisle MACOS_TEST_RUNNER=macos-test-runner MACOS_TEST_RESULTS="$PWD/results" \
    /usr/bin/python3 -I script/profile.py prepare profile-time 2>"$stub/profile-error" ||
    ! grep -q '拒绝' "$stub/profile-error"; then
    echo '伪造共享机变量通过了专项检查入口' >&2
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
# 超过单次传输上限时仍从同一项目入口排队，传回原调度器的退出码。
cat > "$stub/macos-test-vm" <<'STUB'
#!/usr/bin/python3
import sys

def main(*, transfer):
    assert callable(transfer)
    assert sys.argv[1:6] == ["run", "--project", "cacrframeisle", "--script", "script/check.sh"]
    assert sys.argv[8:] == ["--input", "script/verify-tests.jq", "--input", "script/diagnostics.py",
                            "--input", "script/profile.py", "--input", "tests.tgz", "--input", "tests.sha256", "--", "test-all"]
    return 43

def cli(callback):
    sys.exit(callback())

if __name__ == "__main__":
    sys.exit(44)
STUB
status=0
LARGE_PACKAGE=YES ./script/check.sh test-all || status=$?
[[ $status == 43 ]] || { echo "大包没有通过共享调度器分块传输，退出码为 $status" >&2; exit 1; }
# 大包仍由共享调度器分配实例与任务目录，分块传输遇到错误不得解包。
/usr/bin/python3 -I - <<'PY'
import hashlib
import io
import runpy
import types

upload = runpy.run_path("script/transfer-tests.py")["upload"]
vm = "macos-test-runner"
work = "/tmp/macos-tests.cacrframeisle.example1"
data = b"m" * (2 * 1024 * 1024) + b"end"
blocks = []
extracted = []

def send(*args, **options):
    assert args[0] == "exec" and options["check"]
    if args[1] == "-i":
        assert args[2] == vm and args[-1] == work + "/snapshot.tar"
        blocks.append(options["input"])
    elif args[2] == "/usr/bin/shasum":
        assert args[1] == vm
        digest = hashlib.sha256(b"".join(blocks)).hexdigest() if intact else "invalid"
        return types.SimpleNamespace(stdout=digest + "  snapshot.tar")
    else:
        assert args[1:] == (vm, "/usr/bin/tar", "-xf", work + "/snapshot.tar", "-C", work)
        extracted.append(work)

for host, path, intact in [(vm, work + "/..", True), ("invalid", work, True), (vm, work, False)]:
    try:
        upload(send, host, path, io.BytesIO(data))
        raise AssertionError("没有拒绝错误的任务路径、测试机或摘要")
    except RuntimeError:
        assert not extracted
        assert not intact or not blocks
    blocks.clear()
intact = True
upload(send, vm, work, io.BytesIO(data))
assert len(blocks) == 2 and b"".join(blocks) == data and extracted == [work]
PY
echo "全部测试入口已验证，调度失败不会退回本机。"
