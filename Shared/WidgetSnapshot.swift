import Foundation
import OSLog
import Security

/// What the widgets show: the container system's state, its combined CPU history and
/// memory, and every container with its own CPU and memory. The app writes it to the
/// App Group folder the app and the widget extension share; widgets can't reach the
/// container system themselves, because widget extensions must be sandboxed.
struct WidgetSnapshot: Codable, Sendable, Equatable {
    enum SystemState: String, Codable, Sendable {
        case running, stopped, unavailable, unknown

        var displayName: String {
            switch self {
            case .running: "Running"
            case .stopped: "Stopped"
            case .unavailable: "Not installed"
            case .unknown: "Unknown"
            }
        }
    }

    struct Container: Codable, Sendable, Equatable, Identifiable {
        var id: String
        var name: String
        var image: String
        var state: ContainerState
        /// Share of the container's allocated cores, 0–100.
        var cpuPercent: Double?
        var memoryBytes: UInt64?
        /// Recent CPU samples, oldest first, 0–100.
        var cpuHistory: [Double]

        var isRunning: Bool { state == .running }
    }

    /// When the app took it.
    var date: Date
    var system: SystemState
    /// Combined CPU of every running container, oldest first, 0–100.
    var cpuHistory: [Double]
    var memoryBytes: UInt64
    /// This Mac's memory (older snapshots hold the containers' limits).
    var memoryLimitBytes: UInt64
    /// The running containers' memory limits added up; nil in older snapshots.
    var memoryAllocatedBytes: UInt64? = nil
    /// Disk space the container system uses (images, containers and volumes); nil
    /// until it's been read, and in snapshots from older versions.
    var diskBytes: UInt64? = nil
    /// The size of the drive it's on, when known.
    var diskCapacityBytes: UInt64? = nil
    /// Everything stored on that drive, the container system's data included.
    var diskUsedBytes: UInt64? = nil
    /// Running containers first, then the rest, each by name.
    var containers: [Container]

    var cpuPercent: Double? { cpuHistory.last }
    var running: [Container] { containers.filter(\.isRunning) }
    var notRunning: [Container] { containers.filter { !$0.isRunning } }

    var memoryFraction: Double {
        memoryLimitBytes > 0 ? min(1, Double(memoryBytes) / Double(memoryLimitBytes)) : 0
    }

    /// `memoryAllocatedBytes` as a share of the Mac's memory; nil when unknown.
    var memoryAllocatedFraction: Double? {
        guard let memoryAllocatedBytes, memoryLimitBytes > 0 else { return nil }
        return min(1, Double(memoryAllocatedBytes) / Double(memoryLimitBytes))
    }

    /// `diskBytes` as a share of the drive; nil when either is unknown.
    var diskFraction: Double? {
        guard let diskBytes, let diskCapacityBytes, diskCapacityBytes > 0 else { return nil }
        return min(1, Double(diskBytes) / Double(diskCapacityBytes))
    }

    /// `diskUsedBytes` as a share of the drive; nil when either is unknown.
    var diskUsedFraction: Double? {
        guard let diskUsedBytes, let diskCapacityBytes, diskCapacityBytes > 0 else { return nil }
        return min(1, Double(diskUsedBytes) / Double(diskCapacityBytes))
    }

    /// Orders containers the way the widgets list them.
    static func sorted(_ containers: [Container]) -> [Container] {
        containers.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

/// A start, stop or refresh tapped in a widget, for the app to carry out.
struct WidgetRequest: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case start, stop, refresh
    }

    var kind: Kind
    var containerID: String?
    var date: Date

    /// Requests older than this are dropped: the app wasn't running when they were made,
    /// and starting or stopping a container long after the tap would surprise.
    static let maxAge: TimeInterval = 60

    /// The requests in `queue` no older than `maxAge` at `now`, oldest first.
    static func unexpired(_ queue: [WidgetRequest], now: Date) -> [WidgetRequest] {
        queue.filter { now.timeIntervalSince($0.date) <= maxAge }.sorted { $0.date < $1.date }
    }
}

/// The folder, files and notification the app and the widget extension share.
enum WidgetShared {
    /// Widget kinds, for reloading their timelines.
    enum Kind {
        static let system = "ContainerSystemWidget"
        static let container = "ContainerWidget"
        static let containers = "ContainersWidget"
        static let overview = "ContainersOverviewWidget"
    }

    /// The URL scheme the widgets open the app with: `container-app://dashboard` and
    /// `container-app://container/<id>`.
    static let urlScheme = "container-app"

    static func dashboardURL() -> URL { URL(string: "\(urlScheme)://dashboard")! }

    static func containerURL(id: String) -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "container"
        components.path = "/" + id
        return components.url ?? dashboardURL()
    }

    /// The App Group this process is signed with. It's read from the signature rather
    /// than hard-coded because release builds prefix it with the Developer ID team.
    static let groupIdentifier: String? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil),
              let groups = value as? [String] else { return nil }
        return groups.first
    }()

    static var folder: URL? {
        guard let groupIdentifier else {
            log.error("No App Group in this process's signature")
            return nil
        }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier)
    }

    static let log = Logger(subsystem: "com.opensoutheners.ContainerApp", category: "widgets")

    private static var snapshotURL: URL? { folder?.appending(path: "widget-snapshot.json") }
    private static var requestsURL: URL? { folder?.appending(path: "widget-requests.json") }

    /// The Darwin notification a widget posts after saving a request.
    static var requestNotificationName: String {
        (groupIdentifier ?? "com.opensoutheners.ContainerApp") + ".widget-request"
    }

    // MARK: Snapshot

    static func readSnapshot() -> WidgetSnapshot? {
        guard let url = snapshotURL else { return nil }
        do {
            return try decoder.decode(WidgetSnapshot.self, from: Data(contentsOf: url))
        } catch {
            log.error("Couldn't read the widget snapshot at \(url.path(percentEncoded: false), privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func writeSnapshot(_ snapshot: WidgetSnapshot) throws {
        guard let url = snapshotURL else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    // MARK: Requests

    /// Adds `request` to the queue and tells the app.
    static func send(_ request: WidgetRequest) throws {
        guard let url = requestsURL else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try coordinated(url) {
            var queue = (try? decoder.decode([WidgetRequest].self, from: Data(contentsOf: url))) ?? []
            queue.append(request)
            try encoder.encode(queue).write(to: url, options: .atomic)
        }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(requestNotificationName as CFString),
            nil, nil, true
        )
    }

    /// Empties the queue, returning the requests no older than `WidgetRequest.maxAge`.
    static func takeRequests(now: Date = Date()) -> [WidgetRequest] {
        guard let url = requestsURL, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return []
        }
        var queue: [WidgetRequest] = []
        try? coordinated(url) {
            queue = (try? decoder.decode([WidgetRequest].self, from: Data(contentsOf: url))) ?? []
            try? FileManager.default.removeItem(at: url)
        }
        return WidgetRequest.unexpired(queue, now: now)
    }

    private static func coordinated(_ url: URL, _ body: () throws -> Void) throws {
        var coordinationError: NSError?
        var bodyError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &coordinationError) { _ in
            do { try body() } catch { bodyError = error }
        }
        if let error = coordinationError ?? bodyError { throw error }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
