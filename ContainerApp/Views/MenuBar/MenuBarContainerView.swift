import SwiftUI

/// The content of the menu bar popover, as stacked cards: the container system (status,
/// combined CPU history, memory, disk), running containers, stopped containers (collapsed),
/// and a dock of app actions.
struct MenuBarContainerView: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @State private var showsStopped = false

    /// Pinned containers are listed in their own card, first, and not again below.
    private var unpinned: [ContainerSummary] {
        model.containers.filter { !model.pinnedContainerIDs.contains($0.id) }
    }

    private var runningContainers: [ContainerSummary] {
        unpinned.filter { $0.state == .running }
    }

    private var stoppedContainers: [ContainerSummary] {
        unpinned.filter { $0.state != .running }
    }

    var body: some View {
        VStack(spacing: 8) {
            systemCard

            if model.systemStatus == .running {
                if !model.pinnedContainers.isEmpty {
                    pinnedCard
                }
                runningCard
                if !stoppedContainers.isEmpty {
                    stoppedCard
                }
            }

            dock
        }
        .padding(10)
        .frame(width: 340)
        .task {
            await model.refresh(quiet: true)
        }
    }

    // MARK: System

    private var systemCard: some View {
        let running = model.systemStatus == .running
        return StatCard(
            title: running ? "CPU" : "Container system",
            systemImage: running ? "cpu" : "server.rack"
        ) {
            if running {
                Text(StatsFormat.percent(model.systemStatsHistory.latestCPUPercent))
                    .font(.caption)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .help("Of this Mac's \(HostHardware.current.cores) cores")
            } else {
                Label(model.systemStatus.displayName, systemImage: statusImage)
                    .font(.caption)
                    .foregroundStyle(statusColor)
            }
        } content: {
            switch model.systemStatus {
            case .running:
                let history = model.systemStatsHistory
                DotMatrixGraph(
                    values: history.cpuPercents, maximum: history.cpuScale,
                    columns: SystemStatsHistory.capacity, color: StatsPalette.cpu
                )
                .padding(.top, 2)
                HStack {
                    Text("Memory")
                    Spacer()
                    Text(StatsFormat.bytes(history.memoryBytes))
                        .fontWeight(.medium)
                        .monospacedDigit()
                }
                CapsuleBar(
                    fraction: history.memoryFraction, color: StatsPalette.memory,
                    underFraction: history.memoryAllocatedFraction
                )
                .help(Self.memoryHelp(history))
                if let disk = model.diskUsage {
                    HStack {
                        Text("Disk")
                        Spacer()
                        Text(StatsFormat.diskBytes(UInt64(clamping: disk.totalBytes)))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    }
                    if let fraction = disk.volumeFraction {
                        CapsuleBar(
                            fraction: fraction, color: StatsPalette.disk,
                            underFraction: disk.volumeUsedFraction
                        )
                        .help(Self.diskHelp(disk))
                    }
                }
            case .stopped:
                Text("The container system isn't running.")
                    .foregroundStyle(.secondary)
                if model.isLoading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Starting…").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Start System") {
                        Task { await model.startSystem() }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            case .unavailable:
                Text("Apple's `container` isn't installed. Install it, then set its path in Settings if it's somewhere unusual.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .unknown:
                Text("Checking the container system…")
                    .foregroundStyle(.secondary)
            }

            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Containers

    private var pinnedCard: some View {
        StatCard(title: "Pinned", systemImage: "pin") {
            containerList(model.pinnedContainers)
        }
    }

    private var runningCard: some View {
        StatCard(title: "Running · \(runningContainers.count)", systemImage: "play.circle") {
            if runningContainers.isEmpty {
                Text(model.pinnedContainers.isEmpty ? "No containers are running." : "No other containers are running.")
                    .foregroundStyle(.secondary)
            } else {
                containerList(runningContainers)
            }
        }
    }

    private var stoppedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showsStopped.toggle() }
            } label: {
                HStack {
                    Label("Stopped · \(stoppedContainers.count)", systemImage: "stop.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showsStopped ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsStopped {
                containerList(stoppedContainers)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .statCardBackground()
    }

    /// Rows, scrolling once there are more than fit comfortably.
    @ViewBuilder
    private func containerList(_ containers: [ContainerSummary]) -> some View {
        let rows = VStack(spacing: 2) {
            ForEach(containers) { container in
                MenuBarContainerRow(container: container)
            }
        }
        if containers.count > 7 {
            ScrollView { rows }
                .frame(height: 7 * 26)
        } else {
            rows
        }
    }

    // MARK: Dock

    private var dock: some View {
        HStack {
            dockButton("Refresh", systemImage: "arrow.clockwise") {
                Task { await model.refresh() }
            }
            Spacer()
            if model.systemStatus == .running {
                dockButton("Stop System", systemImage: "stop.fill") {
                    Task { await model.stopSystem() }
                }
            } else {
                dockButton("Start System", systemImage: "play.fill") {
                    Task { await model.startSystem() }
                }
                .disabled(model.systemStatus == .unavailable || model.isLoading)
            }
            Spacer()
            dockButton("Open Dashboard", systemImage: "macwindow") {
                openDashboard()
            }
            Spacer()
            dockButton("Settings", systemImage: "gearshape") {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Spacer()
            dockButton("Quit Container", systemImage: "power", tint: .red) {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .statCardBackground()
    }

    private func dockButton(
        _ title: String,
        systemImage: String,
        tint: Color = .secondary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func openDashboard() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "containers-window")
    }

    // MARK: Helpers

    /// The memory bar's tooltip: what each part of it stands for.
    static func memoryHelp(_ history: SystemStatsHistory) -> String {
        let used = StatsFormat.bytes(history.memoryBytes)
        let allocated = StatsFormat.bytes(history.memoryAllocatedBytes)
        let host = StatsFormat.bytes(history.hostMemoryBytes)
        return "Used: \(used) · Allocated: \(allocated) of \(host)"
    }

    /// The disk bar's tooltip: what each part of it stands for.
    static func diskHelp(_ disk: DiskUsageSummary) -> String {
        let containers = StatsFormat.diskBytes(UInt64(clamping: disk.totalBytes))
        guard let capacity = disk.volumeCapacityBytes else { return "Containers: \(containers)" }
        let size = StatsFormat.diskBytes(UInt64(clamping: capacity))
        guard let used = disk.volumeUsedBytes else { return "Containers: \(containers) of \(size)" }
        return "Containers: \(containers) · Used: \(StatsFormat.diskBytes(UInt64(clamping: used))) of \(size)"
    }

    private var statusImage: String {
        switch model.systemStatus {
        case .running:     return "checkmark.circle"
        case .stopped:     return "stop.circle"
        case .unavailable: return "exclamationmark.triangle"
        case .unknown:     return "questionmark.circle"
        }
    }

    private var statusColor: Color {
        switch model.systemStatus {
        case .running:     return .green
        case .stopped:     return .orange
        case .unavailable: return .red
        case .unknown:     return .secondary
        }
    }
}
