import SwiftUI

struct ThumbnailButtonStyle: ButtonStyle {
    let selected: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 5)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        selected
                            ? Color.accentColor.opacity(0.13) : Color.primary.opacity(hovering ? 0.07 : 0))
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}

/// 搜索属于缩略图栏。用系统搜索框保留原生清空操作，目录和筛选状态仍由当前窗口持有。
struct FilenameSearch: NSViewRepresentable {
    let browser: BrowserModel

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "搜索文件名"
        field.setAccessibilityLabel("搜索文件名")
        field.setAccessibilityIdentifier("filenameSearch")
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.search(_:))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.browser = browser
        if field.stringValue != browser.query { field.stringValue = browser.query }
        guard browser.viewing.focusSearch else { return }
        // 全屏时搜索框可能刚刚随缩略图栏一起挂载。只聚焦发起请求的活动窗口。
        Task { @MainActor [weak field, weak browser] in
            guard let browser, browser.viewing.focusSearch else { return }
            browser.viewing.focusSearch = false
            guard let field, let window = field.window, window.isKeyWindow, window.attachedSheet == nil else {
                return
            }
            field.selectText(nil)
        }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var browser: BrowserModel

        init(browser: BrowserModel) { self.browser = browser }

        @objc func search(_ field: NSSearchField) {
            browser.query = field.stringValue
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            browser.viewing.editingSearch = true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            browser.viewing.editingSearch = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else {
                return false
            }
            browser.query = textView.string
            return control.window?.makeFirstResponder(nil) == true
        }
    }
}
