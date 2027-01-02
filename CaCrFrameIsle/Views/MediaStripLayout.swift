import SwiftUI

extension MediaStrip {
    var optionsMenu: some View {
        Menu {
            Menu("浏览布局") {
                ForEach(BrowserLayoutMode.allCases, id: \.self) { mode in
                    Button {
                        browser.stripLayout = mode
                        if mode != .filmstrip, browser.stripHeight < 200 { browser.setStripHeight(240) }
                    } label: {
                        if browser.stripLayout == mode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Text(mode.rawValue)
                        }
                    }
                }
            }
            Menu("排序：\(browser.sortOrder?.rawValue ?? "原始顺序")") {
                sortButton(nil)
                ForEach(MediaSortOrder.allCases, id: \.self) { order in
                    sortButton(order)
                }
            }
            Menu("评分与标记筛选") {
                Picker("最低评分", selection: Binding(get: { browser.minRating }, set: { browser.minRating = $0 })) {
                    Text("不限评分").tag(0)
                    ForEach(1...5, id: \.self) { Text("\($0) 星及以上").tag($0) }
                }
                Picker(
                    "保留标记",
                    selection: Binding(get: { browser.pickFilter }, set: { browser.pickFilter = $0 })
                ) {
                    Text("全部").tag(nil as ReviewPick?)
                    Text("已保留").tag(Optional(ReviewPick.keep))
                    Text("已淘汰").tag(Optional(ReviewPick.reject))
                }
                Picker(
                    "色标", selection: Binding(get: { browser.labelFilter }, set: { browser.labelFilter = $0 })
                ) {
                    Text("全部").tag(nil as ReviewLabel?)
                    ForEach(ReviewLabel.allCases.filter { $0 != .none }, id: \.self) { label in
                        Text(label.title).tag(Optional(label))
                    }
                }
            }
        } label: {
            Image(
                systemName: browser.hasMarkFilter
                    ? "line.3.horizontal.decrease.circle.fill" : "slider.horizontal.3")
        }
        .help("浏览布局、排序与筛选")
        .accessibilityLabel("浏览选项")
        .accessibilityIdentifier("stripOptions")
    }

    private func sortButton(_ order: MediaSortOrder?) -> some View {
        let title = order?.rawValue ?? "原始顺序"
        return Button {
            browser.sortOrder = order
        } label: {
            if browser.sortOrder == order {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    var resizeHandle: some View {
        Capsule()
            .fill(.secondary.opacity(0.35))
            .frame(width: 36, height: 4)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($resizeTranslation) { value, translation, _ in
                        translation = value.translation.height
                    }
                    .onEnded { value in
                        browser.setStripHeight(browser.heightForStripDrag(value.translation.height))
                    }
            )
            .accessibilityLabel("调整缩略图栏高度")
            .accessibilityIdentifier("stripResize")
    }

    var panelHeight: CGFloat {
        let base = browser.heightForStripDrag(resizeTranslation)
        return base + (browser.library?.showsOrigins == true ? 16 : 0)
    }

    @ViewBuilder var panel: some View {
        switch browser.stripLayout {
        case .filmstrip: filmstrip
        case .grid: grid
        case .waterfall: waterfall
        }
    }

    private var grid: some View {
        ScrollView(.vertical) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                ForEach(Array(browser.visible.enumerated()), id: \.element.id) { index, item in
                    tile(item, at: index)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .task(id: browser.selected?.previewID) {
            await thumbnails.prefer(browser.selected?.previewID)
        }
    }

    private var waterfall: some View {
        GeometryReader { area in
            let columns = max(2, Int(area.size.width / 150))
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(0..<columns, id: \.self) { column in
                        LazyVStack(spacing: 8) {
                            ForEach(Array(browser.visible.enumerated()), id: \.element.id) { index, item in
                                if index % columns == column {
                                    tile(item, at: index)
                                        .padding(.top, (index / columns) % 3 == 1 ? 18 : 0)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
        }
        .task(id: browser.selected?.previewID) {
            await thumbnails.prefer(browser.selected?.previewID)
        }
    }
}
