import AppIntents
import SwiftUI
import WidgetKit

@main
struct ContainerWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SystemWidget()
        ContainerWidget()
        ContainersWidget()
        OverviewWidget()
    }
}

// MARK: - Widgets

/// Small: the system's state, how many containers run, and their combined CPU.
struct SystemWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.system, provider: SnapshotProvider()) { entry in
            SystemWidgetView(entry: entry)
                .widgetContainer(url: WidgetShared.dashboardURL())
        }
        .configurationDisplayName("Container System")
        .description("Whether the container system is running, with its CPU, memory and disk space.")
        .supportedFamilies([.systemSmall])
    }
}

/// Small: one container you choose, with a button to stop or start it.
struct ContainerWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetShared.Kind.container, intent: SelectContainerIntent.self, provider: ContainerProvider()) { entry in
            ContainerWidgetView(entry: entry)
                .widgetContainer(url: entry.containerID.map(WidgetShared.containerURL(id:)) ?? WidgetShared.dashboardURL())
        }
        .configurationDisplayName("Container")
        .description("One container's CPU and memory, with a button to stop or start it.")
        .supportedFamilies([.systemSmall])
    }
}

/// Medium: the system next to the running containers.
struct ContainersWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.containers, provider: SnapshotProvider()) { entry in
            ContainersWidgetView(entry: entry)
                .widgetContainer(url: WidgetShared.dashboardURL())
        }
        .configurationDisplayName("Running Containers")
        .description("The container system and the containers running on it.")
        .supportedFamilies([.systemMedium])
    }
}

/// Large: the menu bar popover as a widget.
struct OverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.Kind.overview, provider: SnapshotProvider()) { entry in
            OverviewWidgetView(entry: entry)
                .widgetContainer(url: WidgetShared.dashboardURL())
        }
        .configurationDisplayName("Containers")
        .description("The container system with every container, and buttons to stop or start them.")
        .supportedFamilies([.systemLarge])
    }
}

// MARK: - Small: system

struct SystemWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("System", systemImage: "server.rack")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    StatusDot(system: snapshot.system)
                }
                if snapshot.system == .running {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(snapshot.running.count)")
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .widgetAccentable()
                        Text("running")
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    // One row fewer when the disk line needs the room.
                    FittedDotMatrix(values: snapshot.cpuHistory, rows: snapshot.diskBytes == nil ? 6 : 5)
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack {
                            Text("CPU \(StatsFormat.percent(snapshot.cpuPercent))")
                            Spacer(minLength: 4)
                            Text("RAM \(StatsFormat.bytes(snapshot.memoryBytes))")
                        }
                        if let diskBytes = snapshot.diskBytes {
                            Text("Disk \(StatsFormat.diskBytes(diskBytes))")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                } else {
                    Spacer(minLength: 0)
                    SystemNotRunning(system: snapshot.system)
                    Spacer(minLength: 0)
                }
                StaleNote(entry: entry)
            }
        } else {
            NoSnapshot()
        }
    }
}

// MARK: - Small: one container

struct ContainerWidgetView: View {
    let entry: SnapshotEntry

    private var container: WidgetSnapshot.Container? {
        entry.snapshot?.containers.first { $0.id == entry.containerID }
    }

    var body: some View {
        if let snapshot = entry.snapshot, snapshot.system != .running {
            VStack(alignment: .leading) {
                Label("Container", systemImage: "shippingbox")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                SystemNotRunning(system: snapshot.system)
                Spacer()
            }
        } else if let container {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    StateDot(state: container.state)
                    Text(container.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 2)
                    StartStopButton(container: container)
                }
                Text(container.image)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if container.isRunning {
                    FittedDotMatrix(values: container.cpuHistory, rows: 5)
                    ValueRow(title: "CPU", value: StatsFormat.percent(container.cpuPercent))
                    ValueRow(title: "Memory", value: container.memoryBytes.map(StatsFormat.bytes) ?? "–")
                } else {
                    Text(container.state.displayName)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                StaleNote(entry: entry)
            }
        } else if entry.snapshot != nil {
            VStack(alignment: .leading, spacing: 6) {
                Label("Container", systemImage: "shippingbox")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("This container no longer exists.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("Edit the widget to choose another.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        } else {
            NoSnapshot()
        }
    }
}

// MARK: - Medium: containers

struct ContainersWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("System", systemImage: "server.rack")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        StatusDot(system: snapshot.system)
                    }
                    if snapshot.system == .running {
                        // Gives up rows when the disk lines need the room.
                        FittedDotMatrix(values: snapshot.cpuHistory, rows: 6, fitsHeight: true)
                        ValueRow(title: "CPU", value: StatsFormat.percent(snapshot.cpuPercent))
                        ValueRow(title: "Memory", value: StatsFormat.bytes(snapshot.memoryBytes))
                        CapsuleBar(
                            fraction: snapshot.memoryFraction, color: StatsPalette.memory,
                            underFraction: snapshot.memoryAllocatedFraction
                        )
                        DiskRows(snapshot: snapshot)
                    } else {
                        Spacer(minLength: 0)
                        SystemStatusLabel(system: snapshot.system)
                    }
                    StaleNote(entry: entry)
                }
                .frame(width: 128)

                Divider()

                VStack(alignment: .leading, spacing: 2) {
                    if snapshot.system == .running {
                        Label("Running · \(snapshot.running.count)", systemImage: "play.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 2)
                        if snapshot.running.isEmpty {
                            Text("No containers are running.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(snapshot.running.prefix(4)) { container in
                            ContainerRow(container: container, showsButton: false)
                        }
                        Spacer(minLength: 0)
                        FooterCounts(snapshot: snapshot, shownRunning: 4)
                    } else {
                        Spacer(minLength: 0)
                        SystemNotRunning(system: snapshot.system)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            NoSnapshot()
        }
    }
}

// MARK: - Large: overview

struct OverviewWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            VStack(alignment: .leading, spacing: 8) {
                systemCard(snapshot)

                if snapshot.system == .running {
                    // As many rows as the space left holds: the system card's height
                    // changes with the disk rows, and clipped content gets centred.
                    GeometryReader { geometry in
                        containerCards(snapshot, height: geometry.size.height)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                } else {
                    Spacer(minLength: 0)
                }

                HStack {
                    if entry.isStale {
                        StaleNote(entry: entry)
                    } else {
                        Text("Updated \(snapshot.date, style: .time)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(intent: RefreshWidgetsIntent()) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh")
                    Link(destination: WidgetShared.dashboardURL()) {
                        Image(systemName: "macwindow")
                    }
                    .help("Open Dashboard")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        } else {
            NoSnapshot()
        }
    }

    @ViewBuilder
    private func containerCards(_ snapshot: WidgetSnapshot, height: CGFloat) -> some View {
        let budget = Self.rowBudget(
            height: height, running: snapshot.running.count, stopped: snapshot.notRunning.count
        )
        VStack(alignment: .leading, spacing: Self.cardSpacing) {
            containersCard(
                title: "Running · \(snapshot.running.count)", systemImage: "play.circle",
                containers: Array(snapshot.running.prefix(budget.running)),
                empty: "No containers are running."
            )
            if budget.stopped > 0 {
                containersCard(
                    title: "Stopped · \(snapshot.notRunning.count)", systemImage: "stop.circle",
                    containers: Array(snapshot.notRunning.prefix(budget.stopped)), empty: nil
                )
            }
        }
    }

    // A containers card: vertical padding, title (about 13 pt, rounded up) and its
    // bottom padding, then rows with the stack's spacing above each.
    private static let cardSpacing: CGFloat = 8
    private static let cardChrome: CGFloat = 16 + 14 + 2
    private static let rowPitch: CGFloat = ContainerRow.height + 2

    /// How many running and stopped containers fit in `height`: running first, then a
    /// stopped card if a row of it still fits.
    static func rowBudget(height: CGFloat, running: Int, stopped: Int) -> (running: Int, stopped: Int) {
        func rows(in height: CGFloat) -> Int {
            max(0, Int(((height - cardChrome) / rowPitch).rounded(.down)))
        }
        let shownRunning = min(running, rows(in: height))
        // An empty running card shows a one-line message instead.
        let runningCard = cardChrome + CGFloat(max(shownRunning, 1)) * rowPitch
        let shownStopped = min(stopped, rows(in: height - runningCard - cardSpacing))
        return (shownRunning, shownStopped)
    }

    private func systemCard(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if snapshot.system == .running {
                    Label("CPU", systemImage: "cpu")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(StatsFormat.percent(snapshot.cpuPercent))
                        .font(.caption)
                        .fontWeight(.medium)
                        .monospacedDigit()
                } else {
                    Label("Container system", systemImage: "server.rack")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    SystemStatusLabel(system: snapshot.system)
                }
            }
            if snapshot.system == .running {
                FittedDotMatrix(values: snapshot.cpuHistory, rows: 6)
                    .padding(.top, 2)
                ValueRow(title: "Memory", value: StatsFormat.bytes(snapshot.memoryBytes))
                CapsuleBar(
                    fraction: snapshot.memoryFraction, color: StatsPalette.memory,
                    underFraction: snapshot.memoryAllocatedFraction
                )
                DiskRows(snapshot: snapshot)
            } else {
                SystemNotRunning(system: snapshot.system)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .statCardBackground()
    }

    private func containersCard(
        title: String, systemImage: String, containers: [WidgetSnapshot.Container], empty: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            if containers.isEmpty, let empty {
                Text(empty)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(containers) { container in
                ContainerRow(container: container, showsButton: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .statCardBackground()
    }
}

// MARK: - Pieces

/// A container: state dot, name, CPU bar and percentage (or its state), and
/// optionally a stop or start button. Tapping the name opens it in the app.
struct ContainerRow: View {
    static let height: CGFloat = 21

    let container: WidgetSnapshot.Container
    let showsButton: Bool

    var body: some View {
        HStack(spacing: 7) {
            Link(destination: WidgetShared.containerURL(id: container.id)) {
                HStack(spacing: 7) {
                    StateDot(state: container.state)
                    Text(container.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if container.isRunning {
                        CapsuleBar(fraction: (container.cpuPercent ?? 0) / 100, color: StatsPalette.cpu)
                            .frame(width: 44)
                            .widgetAccentable()
                        Text(StatsFormat.percent(container.cpuPercent))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 30, alignment: .trailing)
                    } else {
                        Text(container.state.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            if showsButton {
                StartStopButton(container: container)
            }
        }
        .font(.callout)
        .frame(height: Self.height)
    }
}

struct StartStopButton: View {
    let container: WidgetSnapshot.Container

    var body: some View {
        Group {
            if container.isRunning {
                Button(intent: StopContainerIntent(containerID: container.id)) {
                    Image(systemName: "stop.circle")
                        .foregroundStyle(.red)
                }
                .help("Stop \(container.name)")
            } else {
                Button(intent: StartContainerIntent(containerID: container.id)) {
                    Image(systemName: "play.circle")
                        .foregroundStyle(.green)
                }
                .help("Start \(container.name)")
            }
        }
        .buttonStyle(.plain)
        .font(.body)
    }
}

/// A dot matrix as wide as the space offered, one column per sample.
struct FittedDotMatrix: View {
    let values: [Double]
    /// How many rows it has, or at most has when `fitsHeight` is on.
    let rows: Int
    /// Take as many rows (down to 2) as the height offered holds, for columns whose
    /// other content may not leave room for all of them.
    var fitsHeight = false

    private static let dot: CGFloat = 4
    private static let spacing: CGFloat = 2

    private static func height(rows: Int) -> CGFloat {
        CGFloat(rows) * (dot + spacing) - spacing
    }

    var body: some View {
        GeometryReader { geometry in
            let columns = max(1, Int((geometry.size.width + Self.spacing) / (Self.dot + Self.spacing)))
            let shownRows = fitsHeight
                ? min(rows, max(2, Int((geometry.size.height + Self.spacing) / (Self.dot + Self.spacing))))
                : rows
            // Scaled to the columns that fit, so a peak scrolled out of view doesn't flatten the rest.
            DotMatrixGraph(values: values, maximum: StatsScale.cpu(for: values.suffix(columns)), columns: columns,
                           rows: shownRows, color: StatsPalette.cpu, dotSize: Self.dot, spacing: Self.spacing)
                .widgetAccentable()
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(
            minHeight: fitsHeight ? Self.height(rows: 2) : Self.height(rows: rows),
            maxHeight: Self.height(rows: rows)
        )
    }
}

/// The container system's disk space below memory, with a bar of the drive's used
/// space and the container system's share of it.
struct DiskRows: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        if let diskBytes = snapshot.diskBytes {
            ValueRow(title: "Disk", value: StatsFormat.diskBytes(diskBytes))
            if let fraction = snapshot.diskFraction {
                CapsuleBar(
                    fraction: fraction, color: StatsPalette.disk,
                    underFraction: snapshot.diskUsedFraction
                )
            }
        }
    }
}

struct ValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 4)
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.caption)
        .lineLimit(1)
    }
}

struct StateDot: View {
    let state: ContainerState

    var body: some View {
        Circle()
            .fill(state.color)
            .frame(width: 7, height: 7)
    }
}

struct StatusDot: View {
    let system: WidgetSnapshot.SystemState

    var body: some View {
        Circle()
            .fill(system.color)
            .frame(width: 8, height: 8)
            .accessibilityLabel(system.displayName)
    }
}

struct SystemStatusLabel: View {
    let system: WidgetSnapshot.SystemState

    var body: some View {
        Label(system.displayName, systemImage: system.systemImage)
            .font(.caption)
            .foregroundStyle(system.color)
    }
}

struct SystemNotRunning: View {
    let system: WidgetSnapshot.SystemState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(system == .unavailable ? "Container isn't installed." : "The container system isn't running.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if system == .stopped {
                Text("Start it from the menu bar.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// "+ 2 more running · 2 stopped"
struct FooterCounts: View {
    let snapshot: WidgetSnapshot
    let shownRunning: Int

    var body: some View {
        let more = snapshot.running.count - shownRunning
        let stopped = snapshot.notRunning.count
        let parts = (more > 0 ? ["\(more) more running"] : []) + (stopped > 0 ? ["\(stopped) stopped"] : [])
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Says when the snapshot was taken, if the app hasn't updated it for a while.
struct StaleNote: View {
    let entry: SnapshotEntry

    var body: some View {
        if entry.isStale, let snapshot = entry.snapshot {
            Text("Updated \(snapshot.date, style: .relative) ago")
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(1)
                .help("Open Container to update it")
        }
    }
}

/// Before the app has written a snapshot (it hasn't run since the widget was added).
struct NoSnapshot: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Container", systemImage: "shippingbox")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("Open Container to see your containers here.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension WidgetSnapshot.SystemState {
    var color: Color {
        switch self {
        case .running: .green
        case .stopped: .orange
        case .unavailable: .red
        case .unknown: .secondary
        }
    }

    var systemImage: String {
        switch self {
        case .running: "checkmark.circle"
        case .stopped: "stop.circle"
        case .unavailable: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
    }
}

extension View {
    /// The widget's background, and where tapping its empty space goes.
    func widgetContainer(url: URL) -> some View {
        containerBackground(.background, for: .widget)
            .widgetURL(url)
    }
}

// MARK: - Previews

#Preview("System", as: .systemSmall) {
    SystemWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .preview)
}

#Preview("Container", as: .systemSmall) {
    ContainerWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .preview, containerID: "postgres")
}

#Preview("Containers", as: .systemMedium) {
    ContainersWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .preview)
}

#Preview("Overview", as: .systemLarge) {
    OverviewWidget()
} timeline: {
    SnapshotEntry(date: .now, snapshot: .preview)
}
