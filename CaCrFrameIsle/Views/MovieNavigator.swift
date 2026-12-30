import SwiftUI

/// 时间输入和可编辑的书签都在当前播放窗口内，定位动作复用两个内核的 seek 合并逻辑。
struct MovieNavigator: View {
    let movie: MoviePlayback
    @State private var text = ""
    @State private var message: String?
    @State private var editing: UUID?
    @State private var name = ""
    @State private var clearAll = false

    private var store: MovieBookmarks? { movie.browser?.history.bookmarks }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    bookmarks
                    chapters
                }
                .padding(12)
            }
            Divider()
            HStack {
                if let store, !store.entries.isEmpty {
                    Button("清除全部书签…") { clearAll = true }
                        .buttonStyle(.link)
                        .confirmationDialog(
                            "清除所有视频的 \(store.count) 个书签？", isPresented: $clearAll,
                            titleVisibility: .visible
                        ) {
                            Button("清除全部书签", role: .destructive) { store.clear() }
                            Button("取消", role: .cancel) {}
                        }
                }
                Spacer()
                Button("关闭") { movie.showingNavigation = false }.keyboardShortcut(.cancelAction)
            }
            .controlSize(.small)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 344, height: 376)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("定位与书签", systemImage: "bookmark").font(.headline)
                Spacer()
                Text("时长 \(MovieControls.timestamp(movie.duration))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                TextField("输入时间或偏移量", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(jump)
                    .onChange(of: text) { message = nil }
                Button("跳转", action: jump)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty || !movie.ready)
            }
            Text(message ?? "可输入 1:23.500、+30 或 -5")
                .font(.caption)
                .foregroundStyle(message == nil ? Color.secondary : Color.primary)
        }
        .padding(14)
    }

    private var bookmarks: some View {
        let points = movie.bookmarks
        return Group {
            HStack {
                Text("我的书签 · \(points.count)").fontWeight(.semibold)
                Spacer()
                Button("添加当前位置", systemImage: "plus", action: add)
                    .buttonStyle(.borderless)
                    .disabled(!movie.ready || movie.historyKey == nil)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
            if points.isEmpty {
                Text("播放时按 S 记下这一刻。").font(.callout).foregroundStyle(.secondary).padding(5)
            }
            ForEach(points) { point in
                HStack(spacing: 8) {
                    if editing == point.id {
                        TextField("书签名称", text: $name).onSubmit { save(point) }
                        Button("保存") { save(point) }.disabled(name.count > 64)
                        Button("取消") { editing = nil }
                    } else {
                        destination(point.name.isEmpty ? "未命名书签" : point.name, time: point.seconds, saved: true)
                        Button("重命名书签", systemImage: "pencil") {
                            name = point.name
                            editing = point.id
                        }.labelStyle(.iconOnly).help("重命名书签，最多 64 个字符")
                        Button("删除书签", systemImage: "trash") {
                            if let key = movie.historyKey { store?.remove(point.id, for: key) }
                        }.labelStyle(.iconOnly).help("删除此书签")
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .padding(.horizontal, 8)
                .frame(height: 34)
                .background(.background, in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }

    @ViewBuilder private var chapters: some View {
        let list = movie.chapters
        if !list.isEmpty {
            Text("章节 · \(list.count)").fontWeight(.semibold)
                .padding(.top, 10).padding(.leading, 4)
            ForEach(list.indices, id: \.self) { index in
                let chapter = list[index]
                destination(chapter.title, time: chapter.time, saved: false)
                    .padding(.horizontal, 8)
                    .frame(height: 29)
            }
        }
    }

    private func destination(_ title: String, time: Double, saved: Bool) -> some View {
        Button {
            movie.seek(to: time)
            movie.showingNavigation = false
        } label: {
            HStack(spacing: 7) {
                Image(systemName: saved ? "bookmark.fill" : "play.fill")
                    .foregroundStyle(saved ? Color.accentColor : Color.secondary)
                    .font(.caption)
                Text(title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Text(saved ? MovieTimecode.precise(time) : MovieControls.timestamp(time))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("跳转到 \(title)")
        .disabled(!movie.ready || time >= movie.duration)
    }

    private func jump() {
        if movie.jump(to: text) {
            movie.showingNavigation = false
        } else {
            message = "请检查时间格式，目标须在视频时长内。"
        }
    }

    private func save(_ point: MovieBookmarks.Point) {
        guard let key = movie.historyKey, name.count <= 64 else { return }
        store?.rename(point.id, for: key, to: name)
        editing = nil
    }

    private func add() {
        let result = movie.addBookmark()
        message = result == .added ? nil : movie.notice?.text
    }
}

struct MovieNotice: View {
    let movie: MoviePlayback

    var body: some View {
        if let notice = movie.notice {
            Label(notice.text, systemImage: notice.symbol)
                .font(.callout.monospacedDigit().weight(.medium))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.black.opacity(0.78), in: Capsule())
                .padding(14)
                .allowsHitTesting(false)
                .task(id: notice.id) {
                    try? await Task.sleep(for: .milliseconds(1250))
                    if !Task.isCancelled && movie.notice?.id == notice.id { movie.notice = nil }
                }
        }
    }
}
