import SwiftUI

struct FolderSidebar: View {
    let browser: BrowserModel
    @State private var expanded = true

    private var entries: [SavedFolder] { browser.folders.entries }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.caption.bold())
                        Text("文件夹")
                        Text("\(entries.count)").monospacedDigit()
                    }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .disabled(entries.isEmpty || browser.library == nil)
                Spacer()
                Button("添加文件夹…", systemImage: "folder.badge.plus") {
                    browser.choose(.folder)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("添加一个或多个文件夹 (⇧⌘O)")
                .accessibilityIdentifier("addFolders")
            }
            .padding(.horizontal, 14)
            if (expanded || browser.library == nil) && !entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if entries.count > 1 {
                            folderRow(nil, selected: browser.library?.combined == true)
                        }
                        ForEach(entries) { entry in
                            folderRow(
                                entry, selected: browser.library?.folder?.standardizedFileURL.path == entry.path)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: browser.library == nil ? .infinity : 142)
                .fixedSize(horizontal: false, vertical: browser.library != nil)
            }
        }
        .padding(.top, 9)
        .padding(.bottom, 6)
    }

    private func needsPath(_ entry: SavedFolder) -> Bool {
        entries.contains { $0.name == entry.name && $0.id != entry.id }
    }

    private func folderRow(_ entry: SavedFolder?, selected: Bool) -> some View {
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
                        if let entry, let issue = entry.issue {
                            Label(issue, systemImage: "exclamationmark.triangle")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else if let entry, needsPath(entry) {
                            Text(entry.parent)
                                .font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.head)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 6)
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
            }
        }
        .padding(.horizontal, 8)
        .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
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
