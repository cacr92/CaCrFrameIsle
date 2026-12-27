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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CaCrFrameIsle").font(.title2.bold())
                    Text("版本 \(SoftwareUpdates.version)").foregroundStyle(.secondary)
                }
                Spacer()
                CheckForUpdatesButton(updates: updates)
            }
            Divider()
            VStack(alignment: .leading, spacing: 16) {
                option(
                    "自动检查更新",
                    detail: "应用运行期间每天检查一次。",
                    isOn: Binding(get: { updates.automaticChecks }, set: updates.setAutomaticChecks)
                )
                option(
                    "自动下载并安装更新",
                    detail: updates.automaticChecks ? "在后台下载更新，退出应用时完成安装。" : "开启自动检查后可用。",
                    isOn: Binding(get: { updates.automaticDownloads }, set: updates.setAutomaticDownloads)
                )
                .disabled(!updates.automaticChecks)
            }
            .disabled(updates.startError != nil)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let error = updates.startError {
                    Text(error).foregroundStyle(.red)
                }
                HStack {
                    if let date = updates.lastCheck {
                        Text("上次检查 \(date.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("尚未检查更新")
                    }
                    Spacer()
                    if let url = URL(string: "https://github.com/cacr92/CaCrFrameIsle/releases") {
                        Link("查看 GitHub 发布记录", destination: url)
                            .foregroundStyle(.tint)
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
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Spacer()
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityHint(detail)
        }
    }
}
