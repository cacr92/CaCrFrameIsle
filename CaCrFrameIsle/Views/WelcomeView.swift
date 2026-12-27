import SwiftUI

struct WelcomeView: View {
    let browser: BrowserModel

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 104, height: 104)
                .accessibilityHidden(true)
            Text("CaCrFrameIsle")
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .tracking(-0.6)
            Text(browser.folders.entries.isEmpty ? "打开图片和视频，或一次添加多个文件夹。" : "选择左侧的文件夹重试，或添加新的文件夹。")
                .font(.body)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
            if browser.isLoading {
                ProgressView("正在打开文件夹…")
                    .controlSize(.small)
                    .padding(.top, 18)
            } else {
                actions
                    .controlSize(.large)
                    .padding(.top, 16)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { IslandBackdrop().ignoresSafeArea() }
        .overlay(alignment: .bottomTrailing) {
            SettingsLink {
                Label("版本 \(SoftwareUpdates.version) · 软件更新", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.9))
            .font(.callout)
            .padding(20)
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var actions: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 14) {
                    addFolders.buttonStyle(WelcomeButtonStyle(primary: true))
                    openFiles.buttonStyle(WelcomeButtonStyle(primary: false))
                }
            }
        } else {
            HStack(spacing: 12) {
                addFolders.buttonStyle(.borderedProminent)
                openFiles.buttonStyle(.bordered)
            }
        }
    }

    private var addFolders: some View {
        Button("添加文件夹…", systemImage: "folder.badge.plus") { browser.choose(.folder) }
            .accessibilityIdentifier("openFolder")
    }

    private var openFiles: some View {
        Button("打开文件…", systemImage: "photo.on.rectangle") { browser.choose(.files) }
            .accessibilityIdentifier("openFiles")
    }
}

private struct WelcomeButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(height: 42)
            .background(Color.cyan.opacity(primary ? 0.62 : 0), in: Capsule())
            .viewerGlass(interactive: true)
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

/// 沿用白底图标中的落日、远山和海面，按窗口比例绘制。
private struct IslandBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let sky = CGRect(origin: .zero, size: size)
            let sun = CGPoint(x: width * 0.8, y: height * 0.31)
            let radius = min(width, height) * 0.067
            let warm = Color(red: 1, green: 0.52, blue: 0.32)
            let sea = Color(red: 0.02, green: 0.67, blue: 0.68)
            let deep = Color(red: 0.012, green: 0.10, blue: 0.18)
            context.fill(
                Path(sky),
                with: .linearGradient(
                    Gradient(colors: [deep, Color(red: 0.24, green: 0.21, blue: 0.44), warm, sea]),
                    startPoint: .zero, endPoint: CGPoint(x: width * 0.28, y: height * 0.8)))
            context.fill(
                Path(sky),
                with: .radialGradient(
                    Gradient(colors: [.orange, warm.opacity(0.66), .clear]),
                    center: sun, startRadius: 0, endRadius: width * 0.46))
            context.fill(
                Path(
                    ellipseIn: CGRect(
                        x: sun.x - radius, y: sun.y - radius,
                        width: radius * 2, height: radius * 2)),
                with: .color(Color(red: 1, green: 0.94, blue: 0.74)))
            func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
                CGPoint(x: horizontal * width, y: vertical * height)
            }
            func ridge(
                _ start: CGFloat, _ end: CGFloat, _ first: CGPoint, _ second: CGPoint,
                _ colors: [Color]
            ) {
                var path = Path()
                path.move(to: point(0, start))
                path.addCurve(to: point(1, end), control1: first, control2: second)
                path.addLine(to: point(1, 1))
                path.addLine(to: point(0, 1))
                path.closeSubpath()
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: colors),
                        startPoint: point(0.5, min(start, end) - 0.08), endPoint: point(0.5, 1)))
            }
            ridge(0.52, 0.4, point(0.52, 0.99), point(0.78, 0.43), [.indigo, deep])
            ridge(0.38, 0.64, point(0.27, -0.04), point(0.46, 0.74), [.teal, deep])
            ridge(0.55, 0.52, point(0.32, 0.18), point(0.52, 0.95), [deep, sea])
            ridge(0.76, 0.71, point(0.27, 0.45), point(0.59, 1.08), [.mint, deep])
            ridge(0.88, 0.66, point(0.33, 1.0), point(0.72, 0.62), [sea, deep])
            context.fill(
                Path(sky),
                with: .radialGradient(
                    Gradient(colors: [deep.opacity(0.85), deep.opacity(0.55), .clear]),
                    center: point(0.48, 0.52), startRadius: 0, endRadius: max(260, width * 0.37)))
        }
        .accessibilityHidden(true)
    }
}
