import WidgetKit

/// One widget render: the app's last snapshot (nil when the app has never written
/// one), and for the one-container widget, the container chosen.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    var containerID: String? = nil

    /// The snapshot is older than the app would leave it while running: the app
    /// was probably quit.
    var isStale: Bool {
        guard let snapshot else { return false }
        return date.timeIntervalSince(snapshot.date) > 10 * 60
    }
}

/// How often the widgets reread the snapshot on their own. The app also reloads them
/// whenever a container or the system changes state.
private let refreshInterval: TimeInterval = 5 * 60

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = WidgetShared.readSnapshot()
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? (snapshot ?? .preview) : snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let entry = SnapshotEntry(date: now, snapshot: WidgetShared.readSnapshot())
        completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(refreshInterval))))
    }
}

struct ContainerProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .preview, containerID: "postgres")
    }

    func snapshot(for configuration: SelectContainerIntent, in context: Context) async -> SnapshotEntry {
        let snapshot = WidgetShared.readSnapshot()
        if context.isPreview, snapshot == nil {
            return SnapshotEntry(date: Date(), snapshot: .preview, containerID: "postgres")
        }
        return entry(snapshot, configuration)
    }

    func timeline(for configuration: SelectContainerIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        let now = Date()
        return Timeline(
            entries: [entry(WidgetShared.readSnapshot(), configuration, at: now)],
            policy: .after(now.addingTimeInterval(refreshInterval))
        )
    }

    private func entry(_ snapshot: WidgetSnapshot?, _ configuration: SelectContainerIntent, at date: Date = Date()) -> SnapshotEntry {
        SnapshotEntry(
            date: date,
            snapshot: snapshot,
            containerID: configuration.container?.id ?? snapshot?.containers.first?.id
        )
    }
}

extension WidgetSnapshot {
    /// Shown in the widget gallery before the app has written anything; the same
    /// names as the app's demo mode.
    static let preview: WidgetSnapshot = {
        let wave: (Double, Double) -> [Double] = { base, swing in
            (0..<30).map { index in max(1, base + swing * sin(Double(index) / 3)) }
        }
        return WidgetSnapshot(
            date: Date(),
            system: .running,
            cpuHistory: wave(38, 14),
            memoryBytes: 545 << 20,
            memoryLimitBytes: 16 << 30,
            memoryAllocatedBytes: 6 << 30,
            diskBytes: 14_200_000_000,
            diskCapacityBytes: 494_384_795_648,
            diskUsedBytes: 193_384_795_648,
            containers: [
                Container(id: "web", name: "web", image: "nginx:latest", state: .running,
                          cpuPercent: 12, memoryBytes: 24 << 20, cpuHistory: wave(12, 6)),
                Container(id: "postgres", name: "postgres", image: "postgres:17", state: .running,
                          cpuPercent: 63, memoryBytes: 512 << 20, cpuHistory: wave(55, 15)),
                Container(id: "redis", name: "redis", image: "redis:7", state: .running,
                          cpuPercent: 7, memoryBytes: 9 << 20, cpuHistory: wave(7, 3)),
                Container(id: "worker", name: "worker", image: "alpine:3", state: .stopped,
                          cpuPercent: nil, memoryBytes: nil, cpuHistory: []),
                Container(id: "old-migrate", name: "old-migrate", image: "busybox:latest", state: .exited,
                          cpuPercent: nil, memoryBytes: nil, cpuHistory: []),
            ]
        )
    }()
}
