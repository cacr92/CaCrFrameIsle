"""用合成样本覆盖诊断开关、错误日志、性能阈值和模式隔离，不启动测试宿主。"""
import io
import json
import runpy
import unittest

diagnostics = runpy.run_path("script/diagnostics.py")
profile = runpy.run_path("script/profile.py")
inspect = diagnostics["inspect"]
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
            "profile-guard": " libgmalloc.dylib", "profile-zombies": " NSZombieEnabled",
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

    def test_full_stack_and_phases(self):
        alert = "Thread Performance Checker: User-initiated quality-of-service\nPID: 4, TID: 5\n"
        wait = "0 VideoToolbox 0xa VTParavirtualizationReplyClerkWaitForReply + 1\n"
        deep = "1 MediaToolbox 0xb " + "x" * 1800 + "\n2 AVKitCore 0xc -[AVChapter initWithStartTime:] + 2\n"
        local = "3 CaCrFrameIsle.debug.dylib 0xd MoviePlayback.stop() + 1\n"
        log = TOOLS + "\n" + alert + wait + deep + alert + wait + deep + local
        log += diagnostics["MARKER"] + "\n" + TOOLS + "\n" + alert + "0 XCTestCore 0xa -[XCTBlockingQueue dequeueObject]\n"
        events = diagnostics["audit"](log)
        chapter, project = events["execution"]
        self.assertEqual((chapter["pid"], chapter["tid"], chapter["line"], chapter["endLine"]), (4, 5, 2, 6))
        self.assertEqual(chapter["trigger"], "chapterImage")
        self.assertEqual(project["trigger"], "project")
        self.assertTrue(project["vmWait"])
        enum = events["enumeration"][0]
        self.assertEqual(enum["trigger"], "xctest")
        self.assertTrue(log.splitlines()[enum["line"] - 1].startswith("Thread Performance Checker:"))
        legacy = "Command line invocation:\n" + alert + "Command line invocation:\n -enumerate-tests\n" + alert
        self.assertEqual([len(rows) for rows in diagnostics["audit"](legacy).values()], [1, 1])
        self.assertEqual(diagnostics["audit"](alert)["execution"][0]["trigger"], "unclassified")

    def test_concurrent_test_context_does_not_replace_stack_evidence(self):
        alert = ("Thread Performance Checker: waiting\n"
                 "0 VideoToolbox 0x1 VTParavirtualizationReplyClerkWaitForReply + 1\n"
                 "1 VideoToolbox 0x2 ParavirtualizedVideoDecoder_Invalidate + 1\n"
                 "2 MediaToolbox 0x3 VMC2Invalidate + 1\n")
        log = (TOOLS + "\n◇ Test alpha(value:) started.\n◇ Test beta() started.\n" + alert
               + "✔ Test beta() passed after 0.1 seconds.\n" + alert
               + "✘ Test alpha(value:) with 2 test cases failed after 0.2 seconds.\n" + alert)
        report = inspect("ui", log, SUMMARY)
        self.assertEqual([event["activeTests"] for event in report["threadEvents"]],
                         [["alpha", "beta"], ["alpha"], []])
        self.assertEqual(report["triggers"], {"videoPipeline": 3})
        self.assertEqual(report["threadActions"], {"ParavirtualizedVideoDecoder_Invalidate": 3})
        audit = diagnostics["audit"](log + "◇ Test late() started.\n" + diagnostics["MARKER"] + "\n" + alert)
        self.assertEqual(audit["enumeration"][0]["activeTests"], [])

    def test_interleaved_checker(self):
        interruption = "2026-12-30 17:08:16.315291+0000 CaCrFrameIsle[1253:13130] [player] Async\n"
        log = ("Thread Performance Checker: User-initiated quality-of-service waiting on Default quality-of-servic"
               + interruption + "e class\nPID: 1253, TID: 13120\nBacktrace\n===\n"
               "0 VideoToolbox 0xa VTParavirtualizationReplyClerkWaitForReply + 1\n"
               "1 MediaToolbox 0xb VMC2In" + interruption + "validate + 384\n")
        event, = diagnostics["thread_events"](log)
        self.assertEqual(event["qos"], ["User-initiated", "Default"])
        self.assertTrue(event["vmWait"])
        self.assertEqual((event["trigger"], event["line"], event["endLine"]), ("videoPipeline", 1, 8))

    def test_profile_isolation(self):
        def plan():
            return {"CaCrFrameIsleTests": {
                "TestHostPath": "__TESTROOT__/Debug/CaCrFrameIsle.app",
                "EnvironmentVariables": {}, "TestingEnvironmentVariables": {"DYLD_INSERT_LIBRARIES": "checker"},
            }}

        for tool in sorted(profile["MODES"]):
            data = plan()
            profile["configure"](data, tool)
            target = data["CaCrFrameIsleTests"]
            env = target["EnvironmentVariables"]
            libs = target["TestingEnvironmentVariables"]["DYLD_INSERT_LIBRARIES"]
            self.assertEqual(env["FRAMEISLE_PROFILE"], tool)
            self.assertEqual(env.get("NSZombieEnabled") == "YES", tool == "zombies")
            self.assertEqual(libs, ("/usr/lib/libgmalloc.dylib:" if tool == "guard" else "") + "checker")
        data = plan()
        profile["configure"](data, "guard")
        with self.assertRaises(ValueError):
            profile["configure"](data, "zombies")
        data = plan()
        data["CaCrFrameIsleTests"]["TestHostPath"] = "/Applications/unrelated.app"
        with self.assertRaises(ValueError):
            profile["configure"](data, "time")

    def test_profile_evidence(self):
        pid = "FrameIsleProfile compare pid=12\n"
        samples = "".join(
            "FrameIsleMetrics " + ("reference" if i % 4 in (0, 3) else "current")
            + f'-{i} {{"frame":{i + 1},"cpu":1,"peakMiB":1}}\n' for i in range(10))
        log = pid + samples + "FrameIsleCompleted compare cycles=10\n"
        data = profile["check_cycles"](log, "compare")
        self.assertEqual(data["median"]["current"]["frame"], 6.5)
        for invalid in [pid + log, samples, log.replace("pid=12", "pid=1"),
                        log.replace("current", "reference"), log.replace("cycles=10", "cycles=8"),
                        log.replace('"cpu":1', '"cpu":NaN')]:
            with self.assertRaises(ValueError):
                profile["check_cycles"](invalid, "compare")

    def test_profile_samples(self):
        xml = b"""<node>
        <row><thread><process id="4"><pid>42</pid></process></thread><process ref="4"/></row>
        <row><process ref="4"/></row><row><process id="5"><pid>44</pid></process></row></node>"""
        self.assertEqual(profile["samples"](io.BytesIO(xml), "42"), 2)
        with self.assertRaises(ValueError):
            profile["samples"](io.BytesIO(xml), "41")
        check = profile["check_snapshot"]
        heap = ("Process: CaCrFrameIsle [42]\nAll zones: 4500 nodes malloced - Sizes: 128KB[1]\n"
                "All zones: 4,500 nodes (219999 bytes)\n")
        self.assertEqual(check("allocations", "42", 0, heap),
                         {"scanner": "heap", "liveBlocks": 4500, "liveBytes": 219999})
        clear = "Process 42: 0 leaks for 0 total leaked bytes."
        self.assertEqual(check("leaks", "42", 0, clear)["scans"], 1)
        leaked = "Process 42: 1 leak for 128 total leaked bytes."
        self.assertEqual(check("leaks", "42", 1, leaked)["leakedBytes"], 128)
        for name, pid, code, output in [("leaks", "42", 0, ""), ("leaks", "41", 0, clear),
                                        ("leaks", "42", 2, clear), ("allocations", "41", 0, heap),
                                        ("allocations", "42", 0, "Process 42:")]:
            with self.assertRaises(ValueError):
                check(name, pid, code, output)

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
