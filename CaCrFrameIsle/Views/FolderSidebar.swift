import SwiftUI
import UniformTypeIdentifiers

struct FolderSidebar: View {
    let browser: BrowserModel
    @Environment(\.colorScheme) private var scheme

    // 在透明侧栏内明确文字明度，非活跃窗口也能辨认目录名。
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        let entries = browser.folders.entries
        let root = browser.library?.folder?.standardizedFileURL.path
        let hasBranches = entries.contains { browser.sidebarTree(for: $0).nodes.first?.hasChildren == true }
        let selected = entries.first { $0.path == root }.map {
            FolderSelection(
                root: $0.id, branch: browser.folderExpansion.visibleSelection(browser.branch?.path, in: $0))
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
                if hasBranches {
                    Menu("文件夹层级", systemImage: "chevron.up.chevron.down") {
                        Button("全部展开", systemImage: "chevron.down") {
                            browser.folderExpansion.expandAll()
                        }
                        Button("全部收起", systemImage: "chevron.right") {
                            browser.folderExpansion.collapseAll(entries, tree: browser.sidebarTree)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .labelStyle(.iconOnly)
                    .fixedSize()
                    .frame(width: 24, height: 28)
                    .help("展开或收起所有子文件夹")
                }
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
                            let tree = browser.sidebarTree(for: entry)
                            let hidden = browser.folderExpansion.hiddenBranches(in: entry)
                            ForEach(tree.visibleNodes(collapsed: hidden)) { node in
                                let branch = node.depth == 0 ? nil : node.path
                                let key = FolderSelection(root: entry.id, branch: branch)
                                FolderRow(
                                    browser: browser, entry: entry, selected: selected == key,
                                    node: node, collapsed: hidden.contains(node.path),
                                    alignFolders: hasBranches
                                )
                                .id(key)
                            }
                            if tree.nodes.isEmpty {
                                let key = FolderSelection(root: entry.id, branch: nil)
                                FolderRow(
                                    browser: browser, entry: entry, selected: selected == key,
                                    alignFolders: hasBranches
                                ).id(key)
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
        .onChange(of: entries.map(\.id)) { _, ids in browser.folderExpansion.keepRoots(ids) }
        .foregroundStyle(ink.opacity(0.9))
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private struct FolderSelection: Hashable {
        let root: UUID
        let branch: String?
    }
}

// 拖动只在当前进程和同一份目录列表内有效，不传出磁盘路径、书签或文件内容。
struct FolderDrag: Codable, Transferable, Sendable {
    let scope: UUID
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.cacr.frameisle.folder-order"))
            .visibility(.ownProcess)
    }

    @MainActor
    static func drop(_ items: [Self], on target: UUID, in catalog: FolderCatalog) -> Bool {
        guard items.count == 1, let source = items.first, source.scope == catalog.dragScope else { return false }
        return catalog.move(source.id, to: target)
    }
}

private struct FolderRow: View {
    let browser: BrowserModel
    let entry: SavedFolder?
    let selected: Bool
    var node: FolderTree.Node?
    var collapsed = false
    var alignFolders = false
    private var isRoot: Bool { (node?.depth ?? 0) == 0 }
    private var title: String { isRoot ? entry?.name ?? "全部文件夹" : node?.name ?? "" }
    @State private var hovered = false
    @State private var targeted = false
    private var canMove: Bool { isRoot && entry != nil && browser.folders.entries.count > 1 }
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
        if canMove, let entry {
            row
                .contentShape(Rectangle())
                .draggable(FolderDrag(scope: browser.folders.dragScope, id: entry.id)) {
                    Label(title, systemImage: "folder.fill").padding(8)
                }
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(
                    for: FolderDrag.self,
                    action: { items, _ in FolderDrag.drop(items, on: entry.id, in: browser.folders) },
                    isTargeted: { targeted = $0 })
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 2) {
            if let entry, let node, node.hasChildren {
                let action = collapsed ? "展开" : "收起"
                Button {
                    browser.folderExpansion.toggle(node, in: entry)
                } label: {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(action)\(title)的子文件夹")
                .accessibilityValue(collapsed ? "已收起" : "已展开")
                .help("\(action)子文件夹")
            } else if alignFolders {
                Color.clear.frame(width: 24, height: 1)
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
            if canMove {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 30)
                    .contentShape(Rectangle())
                    .accessibilityLabel("拖动调整文件夹顺序")
                    .help("拖到另一个根文件夹的位置，或右键选择上移、下移")
            }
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
        .padding(.leading, (alignFolders ? 2 : 8) + CGFloat(min(node?.depth ?? 0, 5)) * 14)
        .padding(.trailing, 10)
        .background {
            let selection = Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.14)
            RoundedRectangle(cornerRadius: 9)
                .fill(selected ? selection : Color.primary.opacity(hovered ? 0.065 : 0))
        }
        .onHover { hovered = $0 }
        .contextMenu {
            if let entry {
                if isRoot { folderActions(entry) } else { disclosureAction(entry) }
            }
        }
    }

    private var helpText: String {
        if !isRoot, let node { return node.path }
        guard let entry else { return "合并浏览所有已添加的文件夹" }
        return [entry.path, entry.status?.guidance].compactMap { $0 }.joined(separator: "\n")
    }

    @ViewBuilder
    private func disclosureAction(_ entry: SavedFolder) -> some View {
        if let node, node.hasChildren {
            Button(collapsed ? "展开子文件夹" : "收起子文件夹", systemImage: collapsed ? "chevron.right" : "chevron.down") {
                browser.folderExpansion.toggle(node, in: entry)
            }
        }
    }

    @ViewBuilder
    private func folderActions(_ entry: SavedFolder) -> some View {
        Button(entry.status == nil ? "打开文件夹" : "重试", systemImage: "folder") { browser.browse(entry) }
        disclosureAction(entry)
        if entry.status == .unavailable || entry.status == .notSaved {
            Button("重新添加文件夹…", systemImage: "folder.badge.plus") { browser.choose(.folder) }
        }
        if canMove {
            Divider()
            Button("上移", systemImage: "arrow.up") { browser.folders.move(entry.id, by: -1) }
                .disabled(browser.folders.entries.first?.id == entry.id)
            Button("下移", systemImage: "arrow.down") { browser.folders.move(entry.id, by: 1) }
                .disabled(browser.folders.entries.last?.id == entry.id)
        }
        Divider()
        Button("从列表移除", systemImage: "minus.circle") { browser.forget(entry) }
            .help("只移除列表中的记录，保留磁盘上的文件。")
    }
}
