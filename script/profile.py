"""只在本次共享机目录中为 Swift Testing 的一个离屏用例附加专项工具。"""
import json
import math
import os
from pathlib import Path
import plistlib
import re
import statistics
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

TEMPLATES = {"time": "Time Profiler", "allocations": "Allocations", "leaks": "Leaks"}
MODES = {"compare", "guard", "zombies", *TEMPLATES}
ROOT = Path("compiled/test")
APP = ROOT / "Debug/CaCrFrameIsle.app/Contents/MacOS/CaCrFrameIsle"


def require_guest():
    here = Path.cwd()
    if not (os.getenv("MACOS_TEST_PROJECT") == "cacrframeisle"
            and os.getenv("MACOS_TEST_RUNNER") == "macos-test-runner"
            and re.fullmatch(r"/private/tmp/macos-tests\.cacrframeisle\.[a-zA-Z0-9]+", str(here))
            and Path(os.environ["MACOS_TEST_RESULTS"]).resolve() == here / "results"
            and re.fullmatch(r"VirtualMac\d+,\d+", subprocess.check_output(
                ["/usr/sbin/sysctl", "-n", "hw.model"], text=True).strip())
            and APP.resolve(strict=True) == here / APP):
        sys.exit("拒绝在本项目的独立共享测试机任务之外执行专项分析")


def configure(plan, tool):
    target = plan["CaCrFrameIsleTests"]
    if target["TestHostPath"] != "__TESTROOT__/Debug/CaCrFrameIsle.app":
        raise ValueError("未知测试宿主")
    env = target["EnvironmentVariables"]
    runtime = target["TestingEnvironmentVariables"]
    libraries = runtime["DYLD_INSERT_LIBRARIES"]
    if ("libclang_rt." in libraries or "libgmalloc" in libraries
            or any(k in d for d in (env, runtime) for k in ("NSZombieEnabled", "MallocGuardEdges", "MallocScribble"))):
        raise ValueError("不能混用内存检查器")
    env["FRAMEISLE_PROFILE"] = tool
    if tool == "guard":
        for variables in (env, runtime):
            libraries = variables.get("DYLD_INSERT_LIBRARIES", "")
            variables["DYLD_INSERT_LIBRARIES"] = ("/usr/lib/libgmalloc.dylib:" + libraries).rstrip(":")
    if tool == "zombies":
        env["NSZombieEnabled"] = "YES"


def profile_pid(log, tool):
    matches = re.findall(r"FrameIsleProfile (\w+) pid=(\d+)", log)
    if len(matches) != 1 or matches[0][0] != tool or int(matches[0][1]) < 2:
        raise ValueError("没有唯一匹配的专项宿主标志")
    return matches[0][1]


def target_pid(process, log, tool):
    deadline = time.monotonic() + 90
    while process.poll() is None and time.monotonic() < deadline:
        text = log.read_text(errors="replace")
        if "FrameIsleProfile " in text:
            pid = profile_pid(text, tool)
            binary = subprocess.check_output(["/bin/ps", "-ww", "-p", pid, "-o", "comm="], text=True).strip()
            if Path(binary).resolve(strict=True) != APP.resolve(strict=True) or process.poll() is not None:
                raise ValueError("专项宿主路径与冻结的应用不符，拒绝附加")
            return pid
        time.sleep(0.1)
    raise ValueError("宿主退出或未在限定时间内报告 PID，未附加")


def check_cycles(log, tool):
    profile_pid(log, tool)
    completed = re.findall(r"FrameIsleCompleted (\w+) cycles=(\d+)", log)
    if len(completed) != 1 or completed[0][0] != tool:
        raise ValueError("没有唯一的专项完成标志")
    count = int(completed[0][1])
    rows = re.findall(r"^FrameIsleMetrics (\w+)-(\d+) (.+)$", log, re.MULTILINE)
    if not count or len(rows) != count or (tool == "compare" and count != 10):
        raise ValueError("专项轮数不符")
    samples = {"reference": [], "current": []}
    for index, (label, number, raw) in enumerate(rows):
        reference = tool == "compare" and index % 4 in (0, 3)
        if int(number) != index or label != ("reference" if reference else "current"):
            raise ValueError("专项轮次或对照顺序错误")
        values = json.loads(raw)
        if set(values) != {"frame", "cpu", "peakMiB"} or not all(
                type(v) in (float, int) and math.isfinite(v) and v > 0 for v in values.values()):
            raise ValueError("专项测量无效")
        if index >= 2 and tool == "compare":
            samples[label].append(values)
    result = {"cycles": count}
    if tool == "compare":
        result["median"] = {key: {field: statistics.median(v[field] for v in data)
                                  for field in ("frame", "cpu")} for key, data in samples.items()}
    return result


def record(pid, tool, reports):
    trace = reports / (tool + ".trace")
    with (reports / (tool + "-record.log")).open("w") as output:
        subprocess.run(["xcrun", "xctrace", "record", "--no-prompt", "--template", TEMPLATES[tool],
                        "--attach", pid, "--time-limit", "17s", "--output", str(trace)],
                       stdout=output, stderr=subprocess.STDOUT, timeout=100, check=True)
    return trace


def snapshot(process, log, tool, pid, reports):
    # Xcode 27.3 的 export/toc 没有公开两个内存模板的扫描表。
    # 保留 Instruments 原始记录，等到最后一次解绑完成，再由系统工具交叉核验同一 PID。
    privileges = subprocess.check_output(["/usr/sbin/DevToolsSecurity", "-status"], text=True,
                                        stderr=subprocess.STDOUT)
    groups = subprocess.check_output(["/usr/bin/id", "-Gn"], text=True).split()
    signed = subprocess.check_output(["/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", str(APP)],
                                     stderr=subprocess.DEVNULL)
    if ("currently enabled" not in privileges or not set(groups).intersection({"admin", "_developer"})
            or plistlib.loads(signed).get("com.apple.security.get-task-allow") is not True):
        raise ValueError("未确认现有开发权限或测试宿主调试权限，拒绝请求授权")
    deadline = time.monotonic() + 60
    while f"FrameIsleSnapshot {tool} pid={pid}" not in log.read_text(errors="replace"):
        if process.poll() is not None or time.monotonic() >= deadline:
            raise ValueError("未确认播放循环完成，未采集堆")
        time.sleep(0.2)
    if target_pid(process, log, tool) != pid:
        raise ValueError("测试进程已变更，停止采集")
    command = (["/usr/bin/heap", "-s", "-noContent"] if tool == "allocations"
               else ["/usr/bin/leaks", "-quiet", "-noContent", "-groupByType"])
    result = subprocess.run([*command, pid], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, errors="replace", timeout=32)
    (reports / (tool + "-snapshot.txt")).write_text(result.stdout)
    return check_snapshot(tool, pid, result.returncode, result.stdout)


def check_snapshot(tool, pid, code, text):
    if tool == "leaks":
        match = re.search(rf"Process {pid}:\s*([\d,]+) leaks? for ([\d,]+) total leaked bytes", text)
        if not match or code not in (0, 1):
            raise ValueError(f"leaks 未返回目标进程的有效扫描摘要，退出码 {code}")
        count, size = [int(n.replace(",", "")) for n in match.groups()]
        if code and not count:
            raise ValueError("leaks 退出状态与扫描摘要不符")
        return {"scanner": "leaks", "scans": 1, "leaks": count, "leakedBytes": size}
    if code or not re.search(rf"CaCrFrameIsle\s+\[{pid}\]|Process {pid}:", text):
        raise ValueError(f"heap 未返回本次宿主快照，退出码 {code}")
    # heap 的 Sizes 行是分布，后面的 All zones 行才同时给出块数和总字节数。
    match = re.search(r"^All zones: ([\d,]+) nodes \(([\d,]+) bytes\)$", text, re.MULTILINE)
    if not match:
        raise ValueError("没有有效的堆分配统计")
    blocks, size = [int(n.replace(",", "")) for n in match.groups()]
    if not blocks or not size:
        raise ValueError("堆分配统计为空")
    return {"scanner": "heap", "liveBlocks": blocks, "liveBytes": size}


def samples(source, pid):
    # xctrace XML 用 ref 复用线程和进程定义，只统计目标进程本身的样本。
    identifiers = set()
    count = 0
    for _, node in ET.iterparse(source):
        if node.tag == "process" and node.findtext("pid") == pid and node.get("id"):
            identifiers.add(node.get("id"))
        if node.tag == "row":
            target = node.find("process")
            if target is not None and (target.get("ref") or target.get("id")) in identifiers:
                count += 1
            node.clear()
    if not count:
        raise ValueError("没有本次测试宿主的 CPU 采样")
    return count


def analyze(trace, pid, tool):
    cmd = ["xcrun", "xctrace", "export", "--input", str(trace)]
    toc = subprocess.check_output(cmd + ["--toc"], timeout=60)
    tree = ET.fromstring(toc)
    process = tree.find("./run/info/target/process")
    if process is None or process.get("pid") != pid or process.get("name") != "CaCrFrameIsle":
        raise ValueError("录制目录没有本次宿主")
    # 目录包含环境变量，不另存整个目录。
    schemas = sorted({node.get("schema", "") for node in tree.iter("table")})
    report = {"pid": pid, "schemas": schemas, "template": TEMPLATES[tool]}
    if tool == "time":
        temp = Path("time-samples.xml")
        try:
            xpath = '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'
            subprocess.run(cmd + ["--xpath", xpath, "--output", str(temp)], timeout=90, check=True)
            report["samples"] = samples(temp, pid)
        finally:
            temp.unlink(missing_ok=True)
        with trace.with_suffix(".txt").open("w") as out:
            subprocess.run(["xcrun", "xctrace", "show", "--input", str(trace), "--track", "Time Profiler",
                            "--calltree", "Profile", "--top-functions"], stdout=out, check=True, timeout=60)
    else:
        events = trace / "Trace1.run" / f"event_data_{pid}.oa"
        if not events.is_file() or not events.stat().st_size:
            raise ValueError("没有目标进程的分配事件文件，请复核 Xcode 录制格式")
        report["eventFileBytes"] = events.stat().st_size
    return report


def run(mode, tool, options):
    reports = Path("results")
    log = reports / (mode + ".log")
    report = {"mode": mode, "errors": []}
    errors = report["errors"]
    trace = None
    with log.open("w") as output, subprocess.Popen(
            ["xcodebuild", *options], stdout=output, stderr=subprocess.STDOUT) as process:
        if tool in TEMPLATES:
            try:
                pid = target_pid(process, log, tool)
                trace = record(pid, tool, reports)
                if tool in ("allocations", "leaks"):
                    report.update(snapshot(process, log, tool, pid, reports))
                    if report.get("leaks") or report.get("leakedBytes"):
                        errors.append("leaks 发现泄漏对象，请检查快照和分配栈")
            except (OSError, ValueError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
                errors.append(f"录制或采集失败，{error}")
        if process.wait():
            errors.append(f"测试进程退出码 {process.returncode}")
    try:
        report.update(check_cycles(log.read_text(errors="replace"), tool))
        if trace:
            report.update(analyze(trace, pid, tool))
    except (OSError, ValueError, subprocess.SubprocessError, ET.ParseError) as error:
        errors.append(str(error))
    (reports / (mode + "-profile.json")).write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(report, flush=True)
    return int(bool(errors))


if __name__ == "__main__":
    require_guest()
    action, name, *args = sys.argv[1:]
    selected = name.removeprefix("profile-")
    if selected not in MODES or name != "profile-" + selected:
        sys.exit("未知的专项检查")
    if action == "prepare":
        manifest = plistlib.loads((ROOT / "tests.xctestrun").read_bytes())
        configure(manifest, selected)
        with (ROOT / (name + ".xctestrun")).open("xb") as file:
            plistlib.dump(manifest, file)
    elif action == "run" and args[-1:] == ["test-without-building"]:
        sys.exit(run(name, selected, args))
    else:
        sys.exit("仅允许从冻结的测试包准备或运行专项检查")
