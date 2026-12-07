import AppKit

/// Handles files dropped on the Dock icon or opened with Container from Finder (the
/// `CFBundleDocumentTypes` in Info.plist), adding them as Compose projects.
///
/// SwiftUI's `onOpenURL` gets only the first of several files opened at once, so this
/// takes over the "open documents" Apple event, which carries all of them. Links
/// (`container-app://…`) come in a different event and still reach `onOpenURL`.
@MainActor
final class OpenDocumentsHandler: NSObject {
    private let onOpen: ([URL]) -> Void
    private var observer: (any NSObjectProtocol)?

    init(onOpen: @escaping ([URL]) -> Void) {
        self.onOpen = onOpen
        super.init()
        // AppKit installs its own handler while launching; ours must replace it after
        // that, which is what will-finish-launching is for.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.install() }
        }
    }

    private func install() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleOpenDocuments(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    @objc private func handleOpenDocuments(
        _ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor
    ) {
        let urls = Self.fileURLs(in: event)
        guard !urls.isEmpty else { return }
        onOpen(urls)
        showDashboard()
    }

    /// The files an "open documents" event names, in order.
    static func fileURLs(in event: NSAppleEventDescriptor) -> [URL] {
        guard let list = event.paramDescriptor(forKeyword: keyDirectObject) else { return [] }
        guard list.numberOfItems > 0 else { return list.fileURLValue.map { [$0] } ?? [] }
        return (1...list.numberOfItems).compactMap { list.atIndex($0)?.fileURLValue }
    }

    /// Brings the dashboard forward, reopening it through the app's own
    /// `container-app://dashboard` link when it's closed (SwiftUI owns the window).
    private func showDashboard() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: {
            $0.identifier?.rawValue.hasPrefix("containers-window") == true
        }) {
            window.makeKeyAndOrderFront(nil)
            return
        }
        guard let link = URL(string: "\(WidgetShared.urlScheme)://dashboard") else { return }
        // Sent to this copy of the app, not whichever one Launch Services prefers.
        NSWorkspace.shared.open(
            [link], withApplicationAt: Bundle.main.bundleURL,
            configuration: NSWorkspace.OpenConfiguration()
        )
    }
}
