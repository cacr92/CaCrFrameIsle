import AppKit
import SwiftUI

/// 只在指针位于胶片条上方时把滚轮事件换算成前后翻页，不拦截其他区域。
struct StripWheelMonitor: NSViewRepresentable {
    let onStep: @MainActor (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onStep: onStep) }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        context.coordinator.onStep = onStep
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class MonitorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor final class Coordinator {
        weak var view: MonitorView?
        var onStep: @MainActor (Int) -> Void
        private var monitor: Any?
        private var stepper = FilmstripWheelStepper()

        init(onStep: @escaping @MainActor (Int) -> Void) {
            self.onStep = onStep
        }

        func attach(_ view: MonitorView) {
            self.view = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let view = self.view, let window = view.window,
                    event.window === window, !view.isHiddenOrHasHiddenAncestor
                else { return event }
                let area = view.convert(view.bounds, to: nil)
                guard area.contains(event.locationInWindow) else { return event }
                let raw =
                    abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
                    ? event.scrollingDeltaY : event.scrollingDeltaX
                let direction = self.stepper.step(
                    delta: raw, precise: event.hasPreciseScrollingDeltas, phase: event.phase)
                guard direction != 0 else { return nil }
                let onStep = self.onStep
                Task { @MainActor in onStep(direction) }
                return nil
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
