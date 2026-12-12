import AppKit

/// Tells whether any of the app's windows (the dashboard, Settings, the menu bar
/// popover, …) can be seen, and reports when that may have changed. The live poll
/// slows down while none can (`LivePollPace`).
@MainActor
final class SurfaceWatcher {
    private var observers: [any NSObjectProtocol] = []

    /// True while a window other than the menu bar item's own is on screen and not
    /// minimized, on another Space or fully covered.
    static var isShowing: Bool {
        NSApplication.shared.windows.contains(where: isOnScreen)
    }

    static func isOnScreen(_ window: NSWindow) -> Bool {
        window.isVisible
            && window.occlusionState.contains(.visible)
            // The status item lives in a window of its own that is always on screen.
            && window.className != "NSStatusBarWindow"
    }

    /// Calls `onChange` whenever a window is shown, hidden, covered or uncovered.
    func start(onChange: @escaping @MainActor () -> Void) {
        guard observers.isEmpty else { return }
        let names = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.willCloseNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onChange() }
            }
        }
    }
}
