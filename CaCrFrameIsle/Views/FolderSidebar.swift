import SwiftUI

struct FolderSidebar: View {
    let browser: BrowserModel
    @Environment(\.colorScheme) private var scheme

    // 在透明侧栏内明确文字明度，非活跃窗口也能辨认目录名。
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        let entries = browser.folders.entries
        let counts = entries.reduce(into: [String: Int]()) { $0[$1.name, default: 0] += 1 }
        let selected = browser.library?.folder?.standardizedFileURL.path
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("文件夹")
                    .font(.headline)
                Text("\(entries.count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(ink.opacity(0.72))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(ink.opacity(0.08), in: Capsule())
                Spacer()
                Button("添加文件夹…", systemImage: "folder.badge.plus") {
                    browser.choose(.folder)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.body.weight(.medium))
                .frame(width: 24, height: 24)
                .help("添加一个或多个文件夹 (⇧⌘O)")
                .accessibilityIdentifier("addFolders")
            }
            .padding(.horizontal, 18)
            if entries.count > 1 {
                FolderRow(browser: browser, entry: nil, selected: browser.library?.combined == true)
                    .padding(.horizontal, 10)
                Divider().padding(.horizontal, 18)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(entries) { entry in
                            FolderRow(
                                browser: browser, entry: entry, selected: selected == entry.path,
                                showParent: counts[entry.name, default: 0] > 1)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selected, initial: true) {
                    if let selected, let entry = entries.first(where: { $0.path == selected }) {
                        proxy.scrollTo(entry.id)
                    }
                }
            }
        }
        .foregroundStyle(ink.opacity(0.9))
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

private struct FolderRow: View {
    let browser: BrowserModel
    let entry: SavedFolder?
    let selected: Bool
    var showParent = false
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        if entry == nil { return selected ? "square.grid.2x2.fill" : "square.grid.2x2" }
        return selected ? "folder.fill" : "folder"
    }

    var body: some View {
        HStack(spacing: 2) {
            Button {
                browser.browse(entry)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry?.name ?? "全部文件夹")
                            .fontWeight(selected ? .semibold : .regular)
                            .lineLimit(1).truncationMode(.middle)
                        if let issue = entry?.issue {
                            Label(issue, systemImage: "exclamationmark.triangle")
                                .font(.caption).opacity(0.8)
                        } else if let entry, showParent {
                            Text(entry.parent)
                                .font(.caption).opacity(0.75)
                                .lineLimit(1).truncationMode(.head)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(entry?.path ?? "合并浏览所有已添加的文件夹")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let entry {
                Menu("文件夹选项", systemImage: "ellipsis") {
                    folderActions(entry)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("文件夹选项")
                .opacity(selected || hovered ? 1 : 0)
            }
        }
        .padding(.horizontal, 10)
        .background {
            let selection = Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.14)
            RoundedRectangle(cornerRadius: 9)
                .fill(selected ? selection : Color.primary.opacity(hovered ? 0.065 : 0))
        }
        .onHover { hovered = $0 }
        .contextMenu {
            if let entry { folderActions(entry) }
        }
    }

    @ViewBuilder
    private func folderActions(_ entry: SavedFolder) -> some View {
        Button("打开文件夹", systemImage: "folder") { browser.browse(entry) }
        Button("从列表移除", systemImage: "minus.circle") { browser.forget(entry) }
    }
}
