import SwiftUI

struct FolderSidebar: View {
    let browser: BrowserModel

    var body: some View {
        let entries = browser.folders.entries
        let counts = entries.reduce(into: [String: Int]()) { $0[$1.name, default: 0] += 1 }
        let selected = browser.library?.folder?.standardizedFileURL.path
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Group {
                    Text("文件夹")
                    Text("\(entries.count)").monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                Spacer()
                Button("添加文件夹…", systemImage: "folder.badge.plus") {
                    browser.choose(.folder)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
                .help("添加一个或多个文件夹 (⇧⌘O)")
                .accessibilityIdentifier("addFolders")
            }
            .padding(.horizontal, 16)
            if entries.count > 1 {
                FolderRow(browser: browser, entry: nil, selected: browser.library?.combined == true)
                    .padding(.horizontal, 10)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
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
        .padding(.top, 12)
        .padding(.bottom, 6)
    }
}

private struct FolderRow: View {
    let browser: BrowserModel
    let entry: SavedFolder?
    let selected: Bool
    var showParent = false
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 2) {
            Button {
                browser.browse(entry)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: entry == nil ? "square.grid.2x2" : selected ? "folder.fill" : "folder")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry?.name ?? "全部文件夹")
                            .fontWeight(selected ? .semibold : .regular)
                            .lineLimit(1).truncationMode(.middle)
                        if let issue = entry?.issue {
                            Label(issue, systemImage: "exclamationmark.triangle")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if let entry, showParent {
                            Text(entry.parent)
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.head)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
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
        .padding(.horizontal, 8)
        .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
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
