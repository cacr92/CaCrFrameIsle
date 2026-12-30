import SwiftUI

struct WelcomeView: View {
    let browser: BrowserModel
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var introduction: String {
        let folders = browser.folders.entries
        if folders.isEmpty { return "一起浏览多个文件夹中的图片和视频。" }
        if folders.allSatisfy({ $0.status == .empty }) {
            return "已检查所有子文件夹。请添加包含图片或视频的文件夹。"
        }
        if folders.contains(where: { $0.status == .unavailable }) {
            return "请连接磁盘后重试，或重新添加文件夹。"
        }
        return "选择已添加的文件夹继续浏览，或打开其他文件。"
    }

    var body: some View {
        GeometryReader { area in
            let compact = area.size.width < 640 || area.size.height < 480
            VStack(alignment: .leading, spacing: 0) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: compact ? 72 : 96, height: compact ? 72 : 96)
                    .padding(.leading, compact ? -6 : -8)
                    .accessibilityHidden(true)
                Text("CaCrFrameIsle")
                    .font(.system(size: compact ? 34 : 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .tracking(-1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, 10)
                Text(introduction)
                    .font(.system(size: compact ? 14 : 15))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineSpacing(3)
                    .frame(maxWidth: compact ? 300 : 360, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Group {
                    if browser.isLoading {
                        ProgressView("正在打开…").controlSize(.small)
                    } else {
                        actions(stacked: area.size.width < 400, shortcuts: area.size.width >= 520)
                    }
                }
                .padding(.top, compact ? 20 : 28)
            }
            .padding(.horizontal, min(144, area.size.width * 0.085))
            .padding(.bottom, compact ? 36 : 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .background {
            // 将主要操作放在山崖暗部，给右侧的灯塔和落日留出空间。
            Color.black
                .overlay { Image(.islandSunset).resizable().scaledToFill() }
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [
                            .black.opacity(contrast == .increased ? 0.84 : 0.52),
                            .black.opacity(contrast == .increased ? 0.68 : 0.36), .clear,
                        ],
                        startPoint: .leading, endPoint: UnitPoint(x: 0.85, y: 0.5))
                }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.52)], startPoint: .center, endPoint: .bottom)
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomTrailing) {
            SettingsLink {
                HStack(spacing: 8) {
                    Text("版本 \(SoftwareUpdates.version)").monospacedDigit()
                    Divider().frame(height: 12).overlay(.white.opacity(0.4))
                    Label("软件更新", systemImage: "arrow.triangle.2.circlepath").fontWeight(.medium)
                }
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(.black.opacity(reduceTransparency || contrast == .increased ? 1 : 0.48), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .font(.callout)
            .help("打开软件更新设置 (⌘,)")
            .padding(16)
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func actions(stacked: Bool, shortcuts: Bool) -> some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
            GlassEffectContainer(spacing: 10) {
                layout {
                    addFolders(shortcuts)
                        .foregroundStyle(Color(red: 0.03, green: 0.15, blue: 0.19))
                        .background(.white, in: Capsule())
                        .glassEffect(.regular.interactive(), in: Capsule())
                    openFiles(shortcuts)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.32), in: Capsule())
                        .overlay { Capsule().strokeBorder(.white.opacity(0.35)) }
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(.plain)
                .font(.body.weight(.semibold))
            }
        } else {
            layout {
                addFolders(shortcuts).buttonStyle(.borderedProminent)
                openFiles(shortcuts).buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    private func addFolders(_ shortcuts: Bool) -> some View {
        Button {
            browser.choose(.folder)
        } label: {
            actionLabel("添加文件夹…", symbol: "folder.badge.plus", shortcut: shortcuts ? "⇧⌘O" : nil)
        }
        .help("添加一个或多个文件夹 (⇧⌘O)")
        .accessibilityIdentifier("openFolder")
    }

    private func openFiles(_ shortcuts: Bool) -> some View {
        Button {
            browser.choose(.files)
        } label: {
            actionLabel("打开文件…", symbol: "photo.on.rectangle", shortcut: shortcuts ? "⌘O" : nil)
        }
        .help("打开图片或视频 (⌘O)")
        .accessibilityIdentifier("openFiles")
    }

    @ViewBuilder private func actionLabel(_ title: String, symbol: String, shortcut: String?) -> some View {
        let label = HStack(spacing: 10) {
            Label(title, systemImage: symbol)
            if let shortcut {
                Text(shortcut).font(.callout.weight(.medium))
                    .opacity(contrast == .increased ? 1 : 0.8)
                    .accessibilityHidden(true)
            }
        }
        if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
            label.padding(.horizontal, 18).frame(height: 42).contentShape(Capsule())
        } else {
            label
        }
    }
}
