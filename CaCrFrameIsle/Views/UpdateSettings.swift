import SwiftUI

struct CheckForUpdatesButton: View {
    @ObservedObject var updates: SoftwareUpdates

    var body: some View {
        Button("检查更新…", action: updates.check)
            .disabled(!updates.canCheck)
    }
}

struct UpdateSettings: View {
    @ObservedObject var updates: SoftwareUpdates

    // 显式闭包保留主执行器上下文，避免 Swift 6.3.3 为方法引用生成错误的绑定转换。
    var checks: Binding<Bool> {
        Binding(get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) })
    }

    var downloads: Binding<Bool> {
        Binding(get: { updates.automaticDownloads }, set: { updates.setAutomaticDownloads($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CaCrFrameIsle").font(.system(.title2, design: .rounded, weight: .bold))
                    Text("版本 \(SoftwareUpdates.version)")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                CheckForUpdatesButton(updates: updates).controlSize(.large)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    option("自动检查更新", detail: "应用运行时，每天检查一次。", isOn: checks)
                    Divider()
                    option(
                        "自动下载并安装更新",
                        detail: updates.automaticChecks
                            ? "后台下载，完成后询问是否立即重新启动，选择稍后则在退出时自动安装。"
                            : "请先开启自动检查更新。",
                        isOn: downloads
                    )
                    .disabled(!updates.automaticChecks)
                }
                .padding(8)
            }
            .disabled(updates.startError != nil)
            VStack(alignment: .leading, spacing: 10) {
                if let error = updates.startError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Label {
                        if let date = updates.lastCheck {
                            Text("上次检查 \(date.formatted(date: .numeric, time: .shortened))")
                                .monospacedDigit()
                        } else {
                            Text("尚未检查更新")
                        }
                    } icon: {
                        Image(systemName: "clock")
                    }
                    Spacer()
                    if let url = URL(string: "https://github.com/cacr92/CaCrFrameIsle/releases") {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Text("GitHub 发布记录")
                                Image(systemName: "arrow.up.right").font(.caption)
                            }
                        }
                        .fixedSize()
                        .foregroundStyle(.tint)
                        .help("在浏览器中查看 GitHub 发布记录")
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 448)
    }

    private func option(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}
