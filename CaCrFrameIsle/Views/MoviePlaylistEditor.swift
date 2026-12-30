import SwiftUI

struct MovieMembership: View {
    let lists: MoviePlaylists
    let key: String

    var body: some View {
        if !lists.lists.isEmpty {
            Menu("加入或移出片单", systemImage: "text.badge.checkmark") {
                ForEach(lists.lists) { list in
                    Toggle(
                        list.name,
                        isOn: Binding(
                            get: { list.keys.contains(key) },
                            set: { lists.set(list.id, key: key, included: $0) }))
                }
            }
        }
    }
}

struct MoviePlaylistEditor: View {
    let browser: BrowserModel
    let list: MoviePlaylists.List?
    let entries: [MovieList.Row]
    @Binding var selection: UUID?
    @State private var editing = false
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var deleting: MoviePlaylists.List?

    private var lists: MoviePlaylists { browser.history.playlists }

    var body: some View {
        HStack(spacing: 10) {
            if editing {
                TextField("片单名称", text: $name)
                    .onSubmit(save)
                    .help("名称限 64 个字符，不能与其他片单重名")
                Button("取消") { editing = false }
                Button("保存", action: save).buttonStyle(.borderedProminent)
                    .disabled(lists.validTitle(name, excluding: renaming) == nil)
            } else {
                if let list {
                    Picker("当前片单", selection: Binding(get: { list.id }, set: { selection = $0 })) {
                        ForEach(lists.lists) { item in Text(item.name).tag(item.id) }
                    }
                    .labelsHidden()
                    .lineLimit(1)
                    actions(list)
                } else {
                    Text("新建片单，按自己的顺序播放").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("新建片单", systemImage: "plus") { edit(nil) }
                    .labelStyle(.iconOnly).help("新建片单")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.bottom, 10)
        .confirmationDialog(
            "删除片单「\(deleting?.name ?? "")」？",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { item in
            Button("删除片单", role: .destructive) {
                lists.delete(item.id)
                if browser.movies.activeList == item.id { browser.movies.activeList = nil }
                selection = nil
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("只删除片单，原视频会保留。")
        }
    }

    private func actions(_ item: MoviePlaylists.List) -> some View {
        Menu {
            if let version = browser.selected?.previewID, browser.selected?.kind == .movie {
                let key = MovieHistory.key(for: version)
                Button("加入当前视频") { lists.set(item.id, key: key, included: true) }
                    .disabled(item.keys.contains(key))
            }
            Button("加入当前范围的全部视频") { lists.append(entries.map(\.key), to: item.id) }
                .disabled(entries.isEmpty)
            Divider()
            Button("重命名…") { edit(item) }
            Button("删除片单…", role: .destructive) { deleting = item }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("编辑片单")
    }

    private func edit(_ item: MoviePlaylists.List?) {
        renaming = item?.id
        name = item?.name ?? ""
        editing = true
    }

    private func save() {
        guard lists.validTitle(name, excluding: renaming) != nil else { return }
        if let renaming {
            lists.rename(renaming, to: name)
        } else {
            let current = browser.selected.flatMap {
                $0.kind == .movie ? MovieHistory.key(for: $0.previewID) : nil
            }
            selection = lists.create(name, keys: current.map { [$0] } ?? [])
        }
        editing = false
    }
}

struct PlaylistOrdering: ViewModifier {
    let lists: MoviePlaylists
    let id: UUID?
    let key: String
    let history: MovieHistory
    let canMove: Bool
    let before: String?
    let after: String?
    @State private var targeted = false

    func body(content: Content) -> some View {
        if let id, canMove {
            HStack(spacing: 0) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary).frame(width: 22, height: 30).contentShape(Rectangle())
                    .draggable(id.uuidString + key)
                    .accessibilityLabel("拖动调整播放顺序")
                    .help("拖到另一部视频的位置，或右键调整顺序")
                content
            }
            .overlay { if targeted { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor) } }
            .dropDestination(
                for: String.self,
                action: { values, _ in
                    guard values.count == 1, let payload = values.first, payload.hasPrefix(id.uuidString) else {
                        return false
                    }
                    return lists.move(id, key: String(payload.dropFirst(id.uuidString.count)), to: key)
                }, isTargeted: { targeted = $0 }
            )
            .contextMenu {
                Button("上移") { if let before { lists.move(id, key: key, to: before) } }.disabled(before == nil)
                Button("下移") { if let after { lists.move(id, key: key, to: after) } }.disabled(after == nil)
                Divider()
                Button("移出片单") { lists.set(id, key: key, included: false) }
                forget
            }
        } else {
            content.contextMenu {
                MovieMembership(lists: lists, key: key)
                forget
            }
        }
    }

    @ViewBuilder private var forget: some View {
        if history.position(for: key) != nil {
            Button("清除这部视频的观看记录") { history.forget(key) }
        }
    }
}
