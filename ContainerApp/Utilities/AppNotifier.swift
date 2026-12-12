import AppKit
import Foundation
import UserNotifications

/// What a notification about an unexpected stop says. Pure, so the wording is tested
/// without posting anything.
struct StopNotice: Equatable, Sendable {
    /// Reused for the same container, so a newer notice replaces the older one.
    var identifier: String
    var title: String
    var body: String
    /// Set when the notice is about one container: clicking it opens that
    /// container's logs, and it offers Show Logs and Start.
    var containerID: String?

    /// One notice per container for one or two, else a single summary.
    static func notices(for stop: UnexpectedStop, logTails: [String: [String]] = [:]) -> [StopNotice] {
        switch stop {
        case .containers(let ids) where ids.count <= 2:
            return ids.map { id in
                let tail = (logTails[id] ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                return StopNotice(
                    identifier: "stopped-\(id)",
                    title: "\(id) stopped",
                    body: tail.isEmpty ? "It was running and stopped. Open its logs to see why." : tail.joined(separator: "\n"),
                    containerID: id
                )
            }
        case .containers(let ids):
            return [StopNotice(
                identifier: "stopped-several",
                title: "\(ids.count) containers stopped",
                body: ids.joined(separator: ", "),
                containerID: nil
            )]
        case .system(let ids):
            let running = ids.count == 1 ? "1 container was running" : "\(ids.count) containers were running"
            return [StopNotice(
                identifier: "system-stopped",
                title: "The container system stopped",
                body: "\(running): \(ids.joined(separator: ", ")).",
                containerID: nil
            )]
        }
    }
}

/// What a notification about a finished long task (prune, pull, push, save, load,
/// build, recreate) says. It replaces the page's result banner while Container is in
/// the background.
struct CompletionNotice: Equatable, Sendable {
    /// Reused per kind of task, so a newer result replaces the older one.
    var identifier: String
    var title: String
    /// The same text the banner would show, e.g. "Pulled nginx:latest".
    var body: String
    /// Opened when the notice is clicked: `container-app://dashboard/<page>` or
    /// `container-app://container/<id>`.
    var link: URL?

    /// A notice whose click opens the dashboard at `section`.
    init(identifier: String, title: String, body: String, section: SidebarSection) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.link = URL(string: "\(WidgetShared.urlScheme)://dashboard/\(section.rawValue)")
    }

    /// A notice whose click selects the container `containerID`.
    init(identifier: String, title: String, body: String, containerID: String) {
        self.identifier = identifier
        self.title = title
        self.body = body
        var components = URLComponents()
        components.scheme = WidgetShared.urlScheme
        components.host = "container"
        components.path = "/" + containerID
        self.link = components.url
    }

    /// Whether to post the notice rather than show the banner: only while Container
    /// isn't the active app (someone looking at the window sees the banner), with the
    /// Settings toggle on and notifications allowed.
    static func shouldPost(isEnabled: Bool, isAppActive: Bool, isAuthorized: Bool) -> Bool {
        isEnabled && !isAppActive && isAuthorized
    }
}

/// Posts notices about finished tasks; nil in tests, where results go to the banners.
@MainActor
protocol CompletionNotifying: AnyObject {
    /// Asks macOS for permission, once, as a long task starts (the user is there to answer).
    func prepare()
    /// Posts `notice` when `CompletionNotice.shouldPost` allows it; false means the
    /// caller shows its banner instead.
    func deliver(_ notice: CompletionNotice) async -> Bool
}

/// Posts notices about unexpected stops; tests use a recorder instead.
@MainActor
protocol StopNotifying: AnyObject {
    /// Whether the user turned these notifications on in Settings.
    var isEnabled: Bool { get }
    /// Whether pinned containers' starts and stops are notified (Settings).
    var notifiesPinnedChanges: Bool { get }
    func post(_ notices: [StopNotice])
}

extension StopNotifying {
    var notifiesPinnedChanges: Bool { false }
}

/// Posts `StopNotice`s and `CompletionNotice`s through the Notification Center and
/// handles their clicks and buttons. One object, because the center has one delegate.
@MainActor
final class AppNotifier: NSObject, StopNotifying, CompletionNotifying {
    /// UserDefaults key of the Settings toggle for stop notices; off by default.
    static let enabledKey = "notifyUnexpectedStops"
    /// UserDefaults key of the Settings toggle for finished tasks; on by default.
    static let completionsEnabledKey = "notifyFinishedTasks"

    private static let containerCategory = "container-stopped"
    private static let showLogsAction = "show-logs"
    private static let startAction = "start"
    nonisolated private static let containerIDKey = "containerID"
    nonisolated private static let linkKey = "link"

    /// Starts the container with this id (the notice's Start button).
    var onStart: (String) -> Void = { _ in }

    private var center: UNUserNotificationCenter { .current() }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var notifiesPinnedChanges: Bool { PinnedContainers.notifies() }

    /// Whether finished tasks are announced as notifications (Settings; on unless turned off).
    static var completionsEnabled: Bool {
        UserDefaults.standard.object(forKey: completionsEnabledKey) as? Bool ?? true
    }

    override init() {
        super.init()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.containerCategory,
                actions: [
                    UNNotificationAction(identifier: Self.showLogsAction, title: "Show Logs", options: [.foreground]),
                    UNNotificationAction(identifier: Self.startAction, title: "Start", options: []),
                ],
                intentIdentifiers: []
            ),
        ])
    }

    /// Asks macOS for permission to show alerts; true when granted (or already).
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ notices: [StopNotice]) {
        for notice in notices {
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.sound = .default
            if let id = notice.containerID {
                content.categoryIdentifier = Self.containerCategory
                content.userInfo = [Self.containerIDKey: id]
            }
            center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
        }
    }

    func prepare() {
        guard Self.completionsEnabled else { return }
        Task {
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = await Self.requestAuthorization()
        }
    }

    func deliver(_ notice: CompletionNotice) async -> Bool {
        // Cheap checks first: no need to ask the center while the app is in front.
        guard Self.completionsEnabled, !NSApp.isActive else { return false }
        let status = await center.notificationSettings().authorizationStatus
        let authorized = status == .authorized || status == .provisional
        // The app may have come forward while asking.
        guard CompletionNotice.shouldPost(isEnabled: true, isAppActive: NSApp.isActive, isAuthorized: authorized)
        else { return false }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        if let link = notice.link {
            content.userInfo = [Self.linkKey: link.absoluteString]
        }
        do {
            try await center.add(UNNotificationRequest(identifier: notice.identifier, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    /// The dashboard, at the container's logs when there is one.
    private func open(containerID: String?) {
        var components = URLComponents()
        components.scheme = WidgetShared.urlScheme
        if let containerID {
            components.host = "container"
            components.path = "/" + containerID
            components.queryItems = [URLQueryItem(name: "tab", value: ContainerDetailTab.logs.rawValue)]
        } else {
            components.host = "dashboard"
        }
        if let url = components.url {
            NSWorkspace.shared.open(url)
        }
    }

    fileprivate func handle(action: String, containerID: String?, link: String?) {
        if let link, let url = URL(string: link) {
            if action != UNNotificationDismissActionIdentifier { NSWorkspace.shared.open(url) }
            return
        }
        switch action {
        case Self.startAction:
            if let containerID { onStart(containerID) }
        case UNNotificationDismissActionIdentifier:
            break
        default:
            // Clicking the notice, or Show Logs.
            open(containerID: containerID)
        }
    }
}

extension AppNotifier: UNUserNotificationCenterDelegate {
    /// Shows the banner even while the app is active (the menu bar popover is open).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        let containerID = userInfo[Self.containerIDKey] as? String
        let link = userInfo[Self.linkKey] as? String
        await handle(action: action, containerID: containerID, link: link)
    }
}
