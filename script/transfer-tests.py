"""通过共享调度器的 transfer 接口分块发送大包。排队、路由、执行和清理由原入口负责。"""
import hashlib
import re
import runpy
import shutil
import sys


def upload(send, vm, work, stream):
    if vm != "macos-test-runner" or not re.fullmatch(r"/tmp/macos-tests\.cacrframeisle\.[A-Za-z0-9]{6,16}", work):
        raise RuntimeError("测试机或任务目录不匹配")
    archive = work + "/snapshot.tar"
    digest = hashlib.sha256()
    for block in iter(lambda: stream.read(2 * 1024 * 1024), b""):
        digest.update(block)
        send("exec", "-i", vm, "/bin/sh", "-c", '/bin/cat >> "$1"', "transfer", archive,
             input=block, timeout=100, check=True)
    result = send("exec", vm, "/usr/bin/shasum", "-a", "256", archive,
                  text=True, capture_output=True, timeout=100, check=True)
    if not result.stdout.startswith(digest.hexdigest() + " "):
        raise RuntimeError("分块上传后整包摘要不符")
    print("大包传输校验通过", digest.hexdigest(), flush=True)
    send("exec", vm, "/usr/bin/tar", "-xf", archive, "-C", work, timeout=120, check=True)


if __name__ == "__main__":
    if sys.argv[1:6] != ["run", "--project", "cacrframeisle", "--script", "script/check.sh"]:
        sys.exit("仅支持本项目的隔离测试运行入口")
    runner = runpy.run_path(shutil.which("macos-test-vm"))
    runner["cli"](lambda: runner["main"](transfer=upload))
