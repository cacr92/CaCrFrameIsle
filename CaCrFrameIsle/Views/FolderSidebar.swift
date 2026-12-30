import SwiftUI

struct FolderSidebar: View {
    let browser: BrowserModel
    @State private var collapsed: [UUID: Set<String>] = [:]
    @Environment(\.colorScheme) private var scheme

    // 在透明侧栏内明确文字明度，非活跃窗口也能辨认目录名。
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        let entries = browser.folders.entries
        let root = browser.library?.folder?.standardizedFileURL.path
        let selected = entries.first { $0.path == root }.map {
            FolderSelection(root: $0.id, branch: browser.branch?.path)
        }
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("文件夹")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("\(entries.count)")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.opacity(0.72))
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(ink.opacity(0.08), in: Capsule())
                    .accessibilityLabel("\(entries.count) 个文件夹")
                Spacer()
                Button("添加文件夹…", systemImage: "folder.badge.plus") {
                    browser.choose(.folder)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.body.weight(.medium))
                .frame(width: 28, height: 28)
                .help("添加一个或多个文件夹 (⇧⌘O)")
                .accessibilityIdentifier("addFolders")
            }
            .padding(.horizontal, 18)
            if entries.isEmpty {
                Text("添加文件夹后，可以在这里切换浏览。")
                    .font(.callout)
                    .foregroundStyle(ink.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
            } else if entries.count > 1 {
                FolderRow(browser: browser, entry: nil, selected: browser.library?.combined == true)
                    .padding(.horizontal, 10)
                Divider().padding(.horizontal, 18)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(entries) { entry in
                            let tree = tree(for: entry, active: root == entry.path)
                            let hidden = collapsed[entry.id] ?? []
                            ForEach(tree.visibleNodes(collapsed: hidden)) { node in
                                let branch = node.depth == 0 ? nil : node.path
                                let key = FolderSelection(root: entry.id, branch: branch)
                                FolderRow(
                                    browser: browser, entry: entry, selected: selected == key,
                                    node: node, collapsed: hidden.contains(node.path),
                                    toggle: { toggle(node.path, in: entry) }
                                )
                                .id(key)
                            }
                            if tree.nodes.isEmpty {
                                let key = FolderSelection(root: entry.id, branch: nil)
                                FolderRow(browser: browser, entry: entry, selected: selected == key).id(key)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: selected, initial: true) {
                    if let selected { proxy.scrollTo(selected) }
                }
            }
        }
        .foregroundStyle(ink.opacity(0.9))
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private struct FolderSelection: Hashable {
        let root: UUID
        let branch: String?
    }

    private func tree(for entry: SavedFolder, active: Bool) -> FolderTree {
        if active, let tree = browser.library?.sources.first?.contents.tree { return tree }
        return browser.folders.trees[entry.path] ?? FolderTree()
    }

    private func toggle(_ path: String, in entry: SavedFolder) {
        if collapsed[entry.id]?.remove(path) == nil {
            collapsed[entry.id, default: []].insert(path)
        }
    }
}

private struct FolderRow: View {
    let browser: BrowserModel
    let entry: SavedFolder?
    let selected: Bool
    var node: FolderTree.Node?
    var collapsed = false
    var toggle: (() -> Void)?
    private var isRoot: Bool { (node?.depth ?? 0) == 0 }
    private var title: String { isRoot ? entry?.name ?? "全部文件夹" : node?.name ?? "" }
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        if entry == nil { return selected ? "square.grid.2x2.fill" : "square.grid.2x2" }
        return selected ? "folder.fill" : "folder"
    }

    private var parent: String? {
        guard isRoot, let entry else { return nil }
        let title = browser.folders.displayName(for: entry)
        return title == entry.name ? nil : (title as NSString).deletingLastPathComponent
    }

    var body: some View {
        HStack(spacing: 2) {
            if let node, node.hasChildren {
                let action = collapsed ? "展开" : "收起"
                Button {
                    toggle?()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(action)\(title)")
                .help("\(action)子文件夹")
            } else if !isRoot {
                Color.clear.frame(width: 18, height: 1)
            }
            Button {
                browser.browse(entry, branchPath: isRoot ? nil : node?.path)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .fontWeight(selected ? .semibold : .regular)
                            .lineLimit(1).truncationMode(.middle)
                        if let parent {
                            Text(parent)
                                .font(.callout).opacity(0.8)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        if isRoot, let issue = entry?.status {
                            Label(
                                issue.label, systemImage: issue == .empty ? "photo" : "exclamationmark.triangle"
                            )
                            .font(.callout)
                            .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                    if let node {
                        Text("\(node.range.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .accessibilityLabel("\(node.range.count) 项")
                    }
                }
                .padding(.vertical, 6)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if isRoot, let entry {
                Menu("文件夹选项", systemImage: "ellipsis") {
                    folderActions(entry)
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("文件夹选项")
                .accessibilityLabel("\(browser.folders.displayName(for: entry))的选项")
                .opacity(selected || hovered || entry.status != nil ? 1 : 0)
            }
        }
        .padding(.leading, 8 + CGFloat(min(node?.depth ?? 0, 5)) * 14)
        .padding(.trailing, 10)
        .background {
            let selection = Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.14)
            RoundedRectangle(cornerRadius: 9)
                .fill(selected ? selection : Color.primary.opacity(hovered ? 0.065 : 0))
        }
        .onHover { hovered = $0 }
        .contextMenu {
            if isRoot, let entry { folderActions(entry) }
        }
    }

    private var helpText: String {
        if !isRoot, let node { return node.path }
        guard let entry else { return "合并浏览所有已添加的文件夹" }
        return [entry.path, entry.status?.guidance].compactMap { $0 }.joined(separator: "\n")
    }

    @ViewBuilder
    private func folderActions(_ entry: SavedFolder) -> some View {
        Button(entry.status == nil ? "打开文件夹" : "重试", systemImage: "folder") { browser.browse(entry) }
        if entry.status == .unavailable || entry.status == .notSaved {
            Button("重新添加文件夹…", systemImage: "folder.badge.plus") { browser.choose(.folder) }
        }
        Divider()
        Button("从列表移除", systemImage: "minus.circle") { browser.forget(entry) }
            .help("只移除列表中的记录，保留磁盘上的文件。")
    }
}
