import SwiftUI

extension MediaStrip {
    var layoutMenu: some View {
        Menu {
            ForEach(BrowserLayoutMode.allCases, id: \.self) { mode in
                Button {
                    browser.stripLayout = mode
                    if mode != .filmstrip, browser.stripHeight < 200 { browser.setStripHeight(240) }
                } label: {
                    Label(mode.rawValue, systemImage: mode.symbol)
                }
            }
        } label: {
            Label("浏览布局", systemImage: browser.stripLayout.symbol)
        }
        .accessibilityIdentifier("browseLayout")
    }

    var resizeHandle: some View {
        Capsule()
            .fill(.secondary.opacity(0.35))
            .frame(width: 36, height: 4)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        browser.setStripHeight(browser.stripHeight - value.translation.height)
                    }
            )
            .accessibilityLabel("调整缩略图栏高度")
            .accessibilityIdentifier("stripResize")
    }

    var panelHeight: CGFloat {
        let base = browser.stripLayout == .filmstrip ? browser.stripHeight : max(200, browser.stripHeight)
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
