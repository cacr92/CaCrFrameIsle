import SwiftUI

@main
struct CaCrFrameIsleApp: App {
    @FocusedBinding(\.openMedia) private var openMedia

    var body: some Scene {
        WindowGroup("CaCrFrameIsle") {
            ContentView()
        }
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                Button("打开…") { openMedia = true }
                    .keyboardShortcut("o")
                    .disabled(openMedia == nil)
            }
        }
    }
}

private struct OpenMediaKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var openMedia: Binding<Bool>? {
        get { self[OpenMediaKey.self] }
        set { self[OpenMediaKey.self] = newValue }
    }
}
