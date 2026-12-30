#if DEBUG && FRAMEISLE_TEST_HOST
    import AppKit
    import MachO
    import SwiftUI

    /// 只在隔离测试宿主中标记重试按钮的实际布局，不模拟点击或访问系统辅助功能。
    struct PreviewRetryMarker: NSViewRepresentable {
        final class Anchor: NSView {}

        func makeNSView(context: Context) -> Anchor { Anchor() }
        func updateNSView(_ view: Anchor, context: Context) {}

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Anchor, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions()
        }
    }

    /// 仅由隔离测试命令编入 TEST_HOST。先建立 AppKit 单例，再走与应用相同的 SwiftUI 入口。
    @main
    final class FrameIsleTestApplication: NSApplication {
        static func main() {
            // 在 AppKit 初始化前拒绝本机直接启动预构建的测试应用。
            var model = [UInt8](repeating: 0, count: 64)
            var size = model.count
            guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0,
                model.prefix(size).starts(with: "VirtualMac".utf8)
            else { exit(2) }
            reportDiagnostics()
            _ = FrameIsleTestApplication.shared
            CaCrFrameIsleApp.main()
        }

        // 仅记录测试宿主实际加载的检查器和两个分配开关，不转储路径或其他环境变量。
        private static func reportDiagnostics() {
            let images = (0..<_dyld_image_count()).compactMap { index in
                _dyld_get_image_name(index).map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent }
            }
            let libraries = images.filter {
                $0.hasPrefix("libclang_rt.") || $0 == "libMainThreadChecker.dylib" || $0 == "libRPAC.dylib"
            }
            var flags = ["MallocScribble", "MallocGuardEdges"].filter {
                ProcessInfo.processInfo.environment[$0] == "1"
            }
            if images.contains("libgmalloc.dylib") { flags.append("libgmalloc.dylib") }
            // 检查 Foundation 的实际开关，不能单靠请求传入的环境变量确认生效。
            let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "NSZombieEnabled")
            if symbol?.load(as: ObjCBool.self).boolValue == true {
                flags.append("NSZombieEnabled")
            }
            print("FrameIsleDiagnostics " + (libraries + flags).sorted().joined(separator: " "))
        }

        // AppKit 启动时会自动向 linkd 注册，临时签名没有服务要求的 Team ID。
        // 仅在测试子类中接管这项非公开的注册入口，不建立连接。接入 App Intents 时须重新评估。
        @objc(_registerApplicationWithUIIntelligence)
        private func skipAutomaticIntentRegistration() {}
    }
#endif
