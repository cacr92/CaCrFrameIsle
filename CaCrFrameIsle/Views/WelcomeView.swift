import SwiftUI

struct WelcomeView: View {
    let browser: BrowserModel
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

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
                Text(browser.folders.entries.isEmpty ? "打开图片和视频，或一次添加多个文件夹。" : "选择左侧的文件夹重试，或添加新的文件夹。")
                    .font(.system(size: compact ? 14 : 15))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.top, 8)
                Group {
                    if browser.isLoading {
                        ProgressView("正在打开…").controlSize(.small)
                    } else {
                        actions(stacked: area.size.width < 400)
                    }
                }
                .padding(.top, compact ? 20 : 28)
            }
            .padding(.horizontal, min(144, area.size.width * 0.085))
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .background {
            // 将主要操作放在山崖暗部，给右侧的灯塔和落日留出空间。
            Color.black
                .overlay { Image(.islandSunset).resizable().scaledToFill() }
                .clipped()
                .overlay {
                    LinearGradient(
                        colors: [.black.opacity(contrast == .increased ? 0.8 : 0.42), .clear],
                        startPoint: .leading, endPoint: UnitPoint(x: 0.7, y: 0.5))
                }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.52)], startPoint: .center, endPoint: .bottom)
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomTrailing) {
            SettingsLink {
                Label("版本 \(SoftwareUpdates.version) · 软件更新", systemImage: "arrow.triangle.2.circlepath")
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.92))
            .font(.callout)
            .padding(16)
        }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func actions(stacked: Bool) -> some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
            GlassEffectContainer(spacing: 10) {
                layout {
                    addFolders
                        .foregroundStyle(Color(red: 0.03, green: 0.15, blue: 0.19))
                        .background(.white, in: Capsule())
                        .glassEffect(.regular.interactive(), in: Capsule())
                    openFiles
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
                addFolders.buttonStyle(.borderedProminent)
                openFiles.buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    private var addFolders: some View {
        Button {
            browser.choose(.folder)
        } label: {
            actionLabel("添加文件夹…", symbol: "folder.badge.plus")
        }
        .help("添加一个或多个文件夹 (⇧⌘O)")
        .accessibilityIdentifier("openFolder")
    }

    private var openFiles: some View {
        Button {
            browser.choose(.files)
        } label: {
            actionLabel("打开文件…", symbol: "photo.on.rectangle")
        }
        .help("打开图片或视频 (⌘O)")
        .accessibilityIdentifier("openFiles")
    }

    @ViewBuilder private func actionLabel(_ title: String, symbol: String) -> some View {
        let label = Label(title, systemImage: symbol)
        if #available(macOS 26, *), !reduceTransparency, contrast == .standard {
            label.padding(.horizontal, 20).frame(height: 42).contentShape(Capsule())
        } else {
            label
        }
    }
}
