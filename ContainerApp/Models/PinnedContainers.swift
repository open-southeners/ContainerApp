import Foundation

/// Containers the user pinned: listed first in the menu bar, with a notification when
/// one starts or stops without the app doing it. Kept by id in UserDefaults.
enum PinnedContainers {
    /// UserDefaults key of the pinned ids, in the order they were pinned.
    static let key = "pinnedContainers"
    /// UserDefaults key of the Settings toggle for pinned-container notices; on by default.
    static let notifyKey = "notifyPinnedChanges"

    static func load(from defaults: UserDefaults) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func save(_ ids: [String], to defaults: UserDefaults) {
        defaults.set(ids, forKey: key)
    }

    /// Whether pinned containers' changes are notified (the toggle defaults to on).
    static func notifies(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: notifyKey) as? Bool ?? true
    }
}

/// A pinned container that started or stopped without the app doing it.
struct PinnedChange: Equatable, Sendable {
    var id: String
    var started: Bool

    var notice: StopNotice {
        StopNotice(
            identifier: "pinned-\(id)",
            title: started ? "\(id) started" : "\(id) stopped",
            body: started
                ? "Your pinned container started outside Container."
                : "Your pinned container was running and stopped. Open its logs to see why.",
            containerID: id
        )
    }
}

/// Compares each live poll's running containers with the last, for pinned ones only.
/// A change the app made itself in the last `expectedWindow` (start, stop, recreate,
/// a Compose command on its project) isn't reported.
struct PinnedChangeWatcher: Sendable {
    static let expectedWindow: TimeInterval = 120

    /// Running container ids at the last poll; nil until there's one to compare with.
    private(set) var running: Set<String>?
    private var expected: [String: Date] = [:]

    /// The app is about to start, stop, delete or recreate these containers.
    mutating func expectChange(of ids: some Sequence<String>, at now: Date = Date()) {
        for id in ids { expected[id] = now }
    }

    /// Feeds one poll. `containers` is nil when the list couldn't be read, which changes
    /// nothing; a system that isn't running starts the comparison over (its own stop
    /// has a notice of its own).
    mutating func observe(
        systemRunning: Bool,
        containers: [ContainerSummary]?,
        pinned: Set<String>,
        at now: Date = Date()
    ) -> [PinnedChange] {
        expected = expected.filter { now.timeIntervalSince($0.value) < Self.expectedWindow }
        guard systemRunning else {
            running = nil
            return []
        }
        guard let containers else { return [] }
        let current = Set(containers.filter { $0.state == .running }.map(\.id))
        defer { running = current }
        guard let previous = running else { return [] }
        return pinned.sorted().compactMap { id in
            let was = previous.contains(id)
            let now = current.contains(id)
            guard was != now, expected[id] == nil else { return nil }
            return PinnedChange(id: id, started: now)
        }
    }
}
