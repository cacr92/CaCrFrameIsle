#if DEBUG && FRAMEISLE_TEST_HOST
    import AppKit

    /// 仅由隔离测试命令编入 TEST_HOST。先建立 AppKit 单例，再走与应用相同的 SwiftUI 入口。
    @main
    final class FrameIsleTestApplication: NSApplication {
        static func main() {
            _ = FrameIsleTestApplication.shared
            CaCrFrameIsleApp.main()
        }

        // AppKit 启动时会自动向 linkd 注册，临时签名没有服务要求的 Team ID。
        // 仅在测试子类中接管这项非公开的注册入口，不建立连接。接入 App Intents 时须重新评估。
        @objc(_registerApplicationWithUIIntelligence)
        private func skipAutomaticIntentRegistration() {}
    }
#endif
