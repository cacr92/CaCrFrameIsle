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
    r"Simultaneous accesses to |warning: data race detected"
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


def inspect(mode, log, summary):
    errors, metrics = [], {}
    active = re.findall(r"^FrameIsleDiagnostics (.*)$", log, re.MULTILINE)
    loaded = set(active[0].split()) if len(active) == 1 else set()
    expected = CHECKERS.copy()
    if mode == "malloc":
        expected.update(MALLOC)
    if mode in SANITIZERS:
        expected.add(f"libclang_rt.{mode}_osx_dynamic.dylib")
    if loaded != expected:
        errors.append(f"检查器不符，缺少 {sorted(expected - loaded)}，额外 {sorted(loaded - expected)}")

    # 保存原日志行号。按栈顶模块汇总等待事件，不能据此认定阻塞的根因。
    waits = collections.Counter()
    for number, line in enumerate(log.splitlines(), 1):
        if FAILURE.search(line):
            errors.append(f"第 {number} 行触发运行时诊断，{line[:200]}")
        if line.startswith("FrameIsleMetrics "):
            _, name, raw = line.split(" ", 2)
            if name in metrics:
                errors.append(f"{name} 性能数据重复")
            metrics[name] = json.loads(raw)
    for event in log.split("Thread Performance Checker:")[1:]:
        frames = re.findall(r"^\s*\d+\s+(\S+)\s+0x", event[:1600], re.MULTILINE)
        module = next((f for f in frames if not f.startswith("libclang_rt.")), "未知")
        waits[module] += 1
    warnings = summary.get("runtimeWarnings", [])
    if warnings:
        errors.append(f"xcresult 有 {len(warnings)} 条运行时警告")
    if mode == "test":
        check_metrics(metrics, errors)
    device = summary["devicesAndConfigurations"][0]["device"]
    return {
        "mode": mode, "loaded": sorted(loaded), "threadPerformance": waits,
        "runtimeWarnings": len(warnings), "metrics": metrics, "errors": errors,
        "device": {key: device[key] for key in ("architecture", "modelName", "osBuildNumber")},
    }


def main(directory, mode):
    summary = json.loads((directory / f"{mode}.json").read_text())
    log = (directory / f"{mode}.log").read_text(errors="replace")
    report = inspect(mode, log, summary)
    output = json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False)
    (directory / f"{mode}-diagnostics.json").write_text(output + "\n")
    print(f"{mode} 已加载 {report['loaded']}，线程性能提示 {dict(report['threadPerformance'])}")
    for message in report["errors"][:20]:
        print(message, file=sys.stderr)
    return int(bool(report["errors"]))


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.argv[2]))
