"""用合成样本覆盖诊断开关、错误日志、性能阈值和模式隔离，不启动测试宿主。"""
import json
import runpy
import unittest

inspect = runpy.run_path("script/diagnostics.py")["inspect"]
SUMMARY = {"devicesAndConfigurations": [{"device": {
    "architecture": "arm64", "modelName": "Virtual Machine", "osBuildNumber": "sample",
}}]}
TOOLS = "FrameIsleDiagnostics libMainThreadChecker.dylib libRPAC.dylib"
VIDEO = {"first": 0.1, "seek": 0.1, "play": 2.1, "frames": 58, "cpu": 0.5, "peakMiB": 600}
SAMPLE = {
    "catalog": {"index": 0.2, "reuse": 0.0001, "filter": 0.1, "shuffle": 0.02},
    "queue": {"index": 0.01, "lookups": 0.01},
    "mpv": VIDEO, "avfoundation": VIDEO,
    **{f"folders{size}": {"median": 0.002} for size in (128, 256, 512, 1024)},
}


def metrics(values):
    return "".join(f"\nFrameIsleMetrics {k} {json.dumps(v)}" for k, v in values.items())


class Diagnostics(unittest.TestCase):
    def test_modes(self):
        for mode, extra in {
            "unit": "", "ui": "", "malloc": " MallocGuardEdges MallocScribble",
            "asan": " libclang_rt.asan_osx_dynamic.dylib", "tsan": " libclang_rt.tsan_osx_dynamic.dylib",
            "ubsan": " libclang_rt.ubsan_osx_dynamic.dylib",
        }.items():
            self.assertFalse(inspect(mode, TOOLS + extra, SUMMARY)["errors"])
            self.assertTrue(inspect(mode, "FrameIsleDiagnostics libRPAC.dylib" + extra, SUMMARY)["errors"])
            if extra:
                self.assertTrue(inspect(mode, TOOLS, SUMMARY)["errors"])
                self.assertTrue(inspect("ui", TOOLS + extra, SUMMARY)["errors"])

    def test_diagnostics(self):
        for message in ("WARNING: ThreadSanitizer: data race", "runtime error: shift",
                        "ERROR: AddressSanitizer: overflow", "Main Thread Checker: UI API called",
                        "malloc: *** error", "Simultaneous accesses to 0x0", "Incorrect actor executor assumption"):
            self.assertTrue(inspect("unit", TOOLS + "\n" + message, SUMMARY)["errors"])
        self.assertTrue(inspect("unit", TOOLS, dict(SUMMARY, runtimeWarnings=[{}]))["errors"])
        log = TOOLS + "\nThread Performance Checker: waiting\n0 libclang_rt.tsan 0x01\n1 VideoToolbox 0xab\n"
        result = inspect("unit", log, SUMMARY)
        self.assertEqual(result["threadPerformance"], {"VideoToolbox": 1})
        self.assertFalse(result["errors"])

    def test_measurements(self):
        good = TOOLS + metrics(SAMPLE)
        self.assertFalse(inspect("test", good, SUMMARY)["errors"])
        self.assertTrue(inspect("test", TOOLS, SUMMARY)["errors"])
        self.assertTrue(inspect("test", good + metrics(SAMPLE), SUMMARY)["errors"])
        for invalid in ({"frames": 2}, {"seek": 8}, {"cpu": -1}, {"first": float("nan")}, {"play": True}):
            data = metrics(dict(SAMPLE, mpv=dict(VIDEO, **invalid)))
            self.assertTrue(inspect("test", TOOLS + data, SUMMARY)["errors"])
            self.assertFalse(inspect("tsan", TOOLS + " libclang_rt.tsan_osx_dynamic.dylib" + data, SUMMARY)["errors"])


if __name__ == "__main__":
    unittest.main()
