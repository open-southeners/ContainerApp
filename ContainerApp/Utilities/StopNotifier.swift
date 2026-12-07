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

/// Posts notices about unexpected stops; tests use a recorder instead.
@MainActor
protocol StopNotifying: AnyObject {
    /// Whether the user turned these notifications on in Settings.
    var isEnabled: Bool { get }
    func post(_ notices: [StopNotice])
}

/// Posts `StopNotice`s through the Notification Center and handles their buttons.
@MainActor
final class StopNotifier: NSObject, StopNotifying {
    /// UserDefaults key of the Settings toggle; off by default.
    static let enabledKey = "notifyUnexpectedStops"

    private static let containerCategory = "container-stopped"
    private static let showLogsAction = "show-logs"
    private static let startAction = "start"
    nonisolated private static let containerIDKey = "containerID"

    /// Starts the container with this id (the notice's Start button).
    var onStart: (String) -> Void = { _ in }

    private var center: UNUserNotificationCenter { .current() }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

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

    fileprivate func handle(action: String, containerID: String?) {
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

extension StopNotifier: UNUserNotificationCenterDelegate {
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
        let containerID = response.notification.request.content.userInfo[Self.containerIDKey] as? String
        await handle(action: action, containerID: containerID)
    }
}
