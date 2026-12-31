"""核对本轮测试进程的诊断与性能数据。只使用 Xcode 自带的 Python 标准库。"""
import collections
import json
import math
from pathlib import Path
import re
import sys

SANITIZERS = ("asan", "tsan", "ubsan")
MALLOC = {"MallocScribble", "MallocGuardEdges"}
CHECKERS = {"libMainThreadChecker.dylib", "libRPAC.dylib"}
FAILURE = re.compile(
    r"(?:ERROR|WARNING|SUMMARY): (?:Address|Thread|UndefinedBehavior|Leak)Sanitizer|"
    r"(?:Address|Thread|UndefinedBehavior)Sanitizer:DEADLYSIGNAL|runtime error:|"
    r"Main Thread Checker:|malloc: \*\*\* error|Incorrect actor executor assumption|"
    r"Simultaneous accesses to |warning: data race detected|message sent to deallocated instance"
)
# 普通测试的严重退化门槛。首帧、定位、播放和列表操作为秒，帧计数为下限。
VIDEO = {"first": 2, "seek": 2, "play": 6, "frames": 15, "cpu": None, "peakMiB": None}
LIMITS = {
    "catalog": {"index": 2, "reuse": 0.1, "filter": 0.6, "shuffle": 0.6},
    "queue": {"index": 0.5, "lookups": 0.5},
    "avfoundation": VIDEO, "mpv": VIDEO,
    **{f"folders{size}": {"median": None} for size in (128, 256, 512, 1024)},
}


def check_metrics(metrics, errors):
    for name, limits in LIMITS.items():
        values = metrics.get(name)
        if not isinstance(values, dict) or values.keys() != limits.keys():
            errors.append(f"{name} 性能数据缺失或字段不匹配")
            continue
        for key, limit in limits.items():
            value = values[key]
            if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
                errors.append(f"{name}.{key} 数据无效")
            elif limit is not None and (value < limit if key == "frames" else value > limit):
                bound = "至少" if key == "frames" else "至多"
                errors.append(f"{name}.{key} 实测 {value}，要求{bound} {limit}")


FRAME = re.compile(r"^\s*\d+\s+(\S+)\s+0x[0-9a-fA-F]+(?:\s+(.*?))?(?: \+ \d+)?$")
MARKER = "===== FrameIsle enumeration ====="


def classify(frames):
    # 等待机制和触发工作是两个独立维度。主入口本身不能证明业务代码发生阻塞。
    project = [f for m, f in frames if m.startswith("CaCrFrameIsle")
               and not (f == "main" or ("TestApplicationC" in f and "main" in f))]
    tests = any(m == "XCTestCore" and "XCTBlockingQueue" in f for m, f in frames)
    if project:
        return "project", project[0]
    if tests:
        return "xctest", "XCTBlockingQueue"
    if any(m.startswith("AVKit") and "AVChapter init" in f for m, f in frames):
        return "chapterImage", "AVKit.AVChapter"
    if any("VTParavirtualizedJPEGSessionCreate" in f for _, f in frames):
        return "jpeg", "VTParavirtualizedJPEGSessionCreate"
    for module, function in frames:
        if module == "MediaToolbox" and function.startswith(("VMC2Create", "VMC2Invalidate")):
            return "videoPipeline", function
    return "unclassified", ""


# 系统日志和检测器共用输出流，时间戳可能插进一行符号或 QoS 字段。
# 仅在解析当前提示时拼回被打断的前缀，原始日志和运行时错误检查保持不变。
INTERLEAVED = re.compile(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+[+-]\d{4}\s+CaCrFrameIsle\[\d+:\d+\]")


def event_lines(lines, start, end):
    pending = ""
    for number in range(start, end):
        line = lines[number]
        interruption = INTERLEAVED.search(line)
        if interruption:
            pending += line[:interruption.start()]
            continue
        yield number, pending + line
        pending = ""
    if pending:
        yield end - 1, pending


# 仅记录日志时序。系统异步回调可以晚于测试结束，不能用时间重叠推断调用者。
TEST_BOUNDARY = re.compile(r"\bTest (\w+)\([^)]*\) (?:with \d+ test cases? )?(started|passed|failed|skipped)\b")


def thread_events(log, offset=0):
    lines = log.splitlines()
    starts = [i for i, line in enumerate(lines) if "Thread Performance Checker:" in line]
    active = set()
    cursor = 0
    for index, end in zip(starts, starts[1:] + [len(lines)]):
        for number in range(cursor, index):
            match = TEST_BOUNDARY.search(lines[number])
            if match:
                if match[2] == "started":
                    active.add(match[1])
                else:
                    active.discard(match[1])
        cursor = index + 1
        frames = []
        pid = tid = None
        last = index
        event = event_lines(lines, index, end)
        _, header = next(event, (index, lines[index]))
        for number, line in event:
            match = FRAME.match(line)
            if match:
                frames.append((match[1], match[2] or ""))
                last = number
            elif frames:
                break
            else:
                ids = re.match(r"PID: (\d+), TID: (\d+)", line)
                if ids:
                    pid, tid = map(int, ids.groups())
                elif line and line != "Backtrace" and not line.startswith("==="):
                    break
        stack = [(m, f) for m, f in frames if not m.startswith("libclang_rt.")]
        top, wait = stack[0] if stack else ("未知", "")
        vm = any(m == "VideoToolbox" and f == "VTParavirtualizationReplyClerkWaitForReply" for m, f in stack)
        action = next((f for m, f in stack if m == "VideoToolbox" and not f.startswith("VTParavirtualization")), wait)
        trigger, symbol = classify(stack)
        yield {
            "line": offset + index + 1, "endLine": offset + last + 1, "pid": pid, "tid": tid,
            "qos": re.findall(r"(\S+) quality-of-service", header),
            "module": top, "wait": wait, "vmWait": vm, "action": action,
            "trigger": trigger, "symbol": symbol, "frames": len(frames), "activeTests": sorted(active),
        }


def phases(log):
    # 兼容已有 Xcode 日志。新报告使用显式边界，不依赖系统语言或 Xcode 输出格式。
    if MARKER in log:
        return log.split(MARKER, 1)
    calls = list(re.finditer(r"^Command line invocation:", log, re.MULTILINE))
    if len(calls) == 2 and "-enumerate-tests" in log[calls[1].start():]:
        point = calls[1].start()
        return log[:point], log[point:]
    return log, ""


def audit(log):
    execution, enumeration = phases(log)
    return {
        "execution": list(thread_events(execution)),
        "enumeration": list(thread_events(enumeration, execution.count("\n"))),
    }


def inspect(mode, log, summary, enumeration=False, offset=0):
    errors, metrics = [], {}
    active = re.findall(r"^FrameIsleDiagnostics (.*)$", log, re.MULTILINE)
    loaded = set(active[0].split()) if len(active) == 1 else set()
    expected = CHECKERS.copy()
    if mode == "malloc":
        expected.update(MALLOC)
    if mode in ("profile-guard", "profile-zombies"):
        expected.add("libgmalloc.dylib" if mode == "profile-guard" else "NSZombieEnabled")
    if mode in SANITIZERS:
        expected.add(f"libclang_rt.{mode}_osx_dynamic.dylib")
    if loaded != expected:
        errors.append(f"检查器不符，缺少 {sorted(expected - loaded)}，额外 {sorted(loaded - expected)}")

    # 保存原日志行号。按栈顶模块汇总等待事件，不能据此认定阻塞的根因。
    events = list(thread_events(log, offset))
    waits = collections.Counter(event["module"] for event in events)
    for number, line in enumerate(log.splitlines(), offset + 1):
        if FAILURE.search(line):
            errors.append(f"第 {number} 行触发运行时诊断，{line[:200]}")
        if line.startswith("FrameIsleMetrics "):
            _, name, raw = line.split(" ", 2)
            if name in metrics:
                errors.append(f"{name} 性能数据重复")
            metrics[name] = json.loads(raw)
    warnings = [] if enumeration else summary.get("runtimeWarnings", [])
    if warnings:
        errors.append(f"xcresult 有 {len(warnings)} 条运行时警告")
    if mode == "test" and not enumeration:
        check_metrics(metrics, errors)
    device = summary["devicesAndConfigurations"][0]["device"]
    return {
        "threadEvents": events, "triggers": collections.Counter(event["trigger"] for event in events),
        "threadActions": collections.Counter(event["action"] or "未知" for event in events),
        "mode": mode, "loaded": sorted(loaded), "threadPerformance": waits,
        "runtimeWarnings": len(warnings), "metrics": metrics, "errors": errors,
        "device": {key: device[key] for key in ("architecture", "modelName", "osBuildNumber")},
    }


def main(directory, mode):
    summary = json.loads((directory / f"{mode}.json").read_text())
    log = (directory / f"{mode}.log").read_text(errors="replace")
    execution, enumeration = phases(log)
    report = inspect(mode, execution, summary)
    check = inspect(mode, enumeration, summary, enumeration=True, offset=execution.count("\n"))
    report["enumeration"] = check
    report["errors"].extend("枚举阶段 " + error for error in check["errors"])
    output = json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False)
    (directory / f"{mode}-diagnostics.json").write_text(output + "\n")
    print(f"{mode} 已加载 {report['loaded']}，线程性能提示 {dict(report['threadPerformance'])}")
    print(f"{mode} 触发路径 {dict(report['triggers'])}，枚举阶段 {dict(check['triggers'])}")
    for message in report["errors"][:20]:
        print(message, file=sys.stderr)
    return int(bool(report["errors"]))


if __name__ == "__main__":
    if sys.argv[1] == "--audit":
        print(json.dumps(audit(Path(sys.argv[2]).read_text(errors="replace")), indent=2, ensure_ascii=False))
    else:
        sys.exit(main(Path(sys.argv[1]), sys.argv[2]))
