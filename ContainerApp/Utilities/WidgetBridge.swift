import Foundation
import WidgetKit

/// Keeps the widgets current and carries out what's tapped in them.
///
/// After every live poll the view model hands over a snapshot. It's written to the
/// shared App Group folder when something changed, and the widgets reload when a
/// container or the system changes state; CPU and memory alone refresh on the widgets'
/// own schedule (every few minutes), because macOS limits how often they reload.
/// Start, stop and refresh taps arrive as a Darwin notification from the widget
/// extension, with the requests queued in the shared folder.
@MainActor
final class WidgetBridge {
    /// Writes at most this often while only the numbers change.
    static let statsWriteInterval: TimeInterval = 30

    private var lastStateKey: [String]?
    /// After a failed write, the next attempt waits this long.
    static let retryInterval: TimeInterval = 60

    private var lastWrite: Date = .distantPast
    private var lastFailure: Date?
    private var lastSnapshot: WidgetSnapshot?
    private var isObserving = false
    private var handler: (@MainActor ([WidgetRequest]) async -> Void)?

    /// Starts listening for widget taps; `handler` carries them out.
    func start(handler: @escaping @MainActor ([WidgetRequest]) async -> Void) {
        self.handler = handler
        guard !isObserving, WidgetShared.groupIdentifier != nil else { return }
        isObserving = true
        // Before the first publish, whose reload then starts the current extension.
        StaleWidgetExtension.terminate()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let bridge = Unmanaged<WidgetBridge>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in await bridge.handleRequests() }
            },
            WidgetShared.requestNotificationName as CFString,
            nil,
            .deliverImmediately
        )
        // Requests made just before launch (a tap that started the app).
        Task { await handleRequests() }
    }

    private func handleRequests() async {
        let requests = WidgetShared.takeRequests()
        guard !requests.isEmpty, let handler else { return }
        await handler(requests)
    }

    /// Saves `snapshot` for the widgets. `force` writes and reloads even if nothing
    /// changed, e.g. after carrying out a widget's request.
    func publish(_ snapshot: WidgetSnapshot, force: Bool = false) {
        let stateKey = Self.stateKey(snapshot)
        let stateChanged = stateKey != lastStateKey
        let statsDue = snapshot.date.timeIntervalSince(lastWrite) >= Self.statsWriteInterval
        guard force || stateChanged || statsDue else { return }
        guard force || stateChanged || !Self.sameNumbers(snapshot, lastSnapshot) else { return }

        // After a failed write (e.g. a build not signed with the team's App Group), try
        // again only now and then, and say so once.
        if let lastFailure, !force, snapshot.date.timeIntervalSince(lastFailure) < Self.retryInterval { return }
        do {
            try WidgetShared.writeSnapshot(snapshot)
        } catch {
            if lastFailure == nil {
                WidgetShared.log.error("Couldn't write the widget snapshot: \(error.localizedDescription, privacy: .public)")
            }
            lastFailure = snapshot.date
            return
        }
        lastFailure = nil
        lastWrite = snapshot.date
        lastSnapshot = snapshot
        lastStateKey = stateKey
        if force || stateChanged {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// What decides an immediate reload: the system's state and each container's.
    nonisolated static func stateKey(_ snapshot: WidgetSnapshot) -> [String] {
        [snapshot.system.rawValue] + snapshot.containers.map { "\($0.id)=\($0.state.rawValue)" }
    }

    private static func sameNumbers(_ lhs: WidgetSnapshot, _ rhs: WidgetSnapshot?) -> Bool {
        guard let rhs else { return false }
        return lhs.cpuHistory == rhs.cpuHistory && lhs.memoryBytes == rhs.memoryBytes
            && lhs.memoryAllocatedBytes == rhs.memoryAllocatedBytes
            && lhs.diskBytes == rhs.diskBytes && lhs.diskUsedBytes == rhs.diskUsedBytes
            && lhs.containers == rhs.containers
    }
}

extension WidgetSnapshot {
    /// The widgets' view of the app's live state.
    static func make(
        status: ContainerSystemStatus,
        containers: [ContainerSummary],
        statsHistory: [String: ContainerStatsHistory],
        systemHistory: SystemStatsHistory,
        diskUsage: DiskUsageSummary? = nil,
        at date: Date = Date()
    ) -> WidgetSnapshot {
        let system: SystemState = switch status {
        case .running: .running
        case .stopped: .stopped
        case .unavailable: .unavailable
        case .unknown: .unknown
        }
        let running = status == .running
        let items = containers.map { container in
            let history = statsHistory[container.id]
            return Container(
                id: container.id,
                name: container.name,
                image: container.image,
                state: container.state,
                cpuPercent: running ? history?.latest?.cpuPercent : nil,
                memoryBytes: running ? history?.latest?.memoryBytes : nil,
                cpuHistory: running ? (history?.samples.compactMap(\.cpuPercent) ?? []) : []
            )
        }
        return WidgetSnapshot(
            date: date,
            system: system,
            cpuHistory: running ? systemHistory.cpuPercents : [],
            memoryBytes: running ? systemHistory.memoryBytes : 0,
            memoryLimitBytes: running ? systemHistory.hostMemoryBytes : 0,
            memoryAllocatedBytes: running ? systemHistory.memoryAllocatedBytes : nil,
            diskBytes: running ? diskUsage.map { UInt64(clamping: $0.totalBytes) } : nil,
            diskCapacityBytes: running ? diskUsage?.volumeCapacityBytes.map { UInt64(clamping: $0) } : nil,
            diskUsedBytes: running ? diskUsage?.volumeUsedBytes.map { UInt64(clamping: $0) } : nil,
            containers: running ? sorted(items) : []
        )
    }
}
