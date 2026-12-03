import SwiftUI

/// Stats view: CPU and memory rings with a dotted history of the last minute,
/// network and disk rates, and the process count. Fed by the view model's live poll.
struct StatsView: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    private var history: ContainerStatsHistory? { model.statsHistory[container.id] }
    private var latest: StatsSample? { history?.latest }

    /// The graphs' time span: one column per live poll.
    private var historySpan: String {
        let seconds = Int(Double(ContainerStatsHistory.capacity) * Double(ContainersViewModel.livePollInterval.components.seconds))
        return "last \(seconds) s"
    }

    var body: some View {
        if container.state != .running {
            EmptyStateView(
                title: "No Stats",
                systemImage: "chart.xyaxis.line",
                description: "Start the container to see its CPU, memory, network and disk use."
            )
        } else if let history, latest != nil {
            ScrollView {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        cpuCard(history)
                        memoryCard(history)
                    }
                    GridRow {
                        networkCard(history)
                        diskCard(history)
                    }
                }
                .padding(14)
            }
        } else {
            ProgressView("Collecting stats…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Cards

    private func cpuCard(_ history: ContainerStatsHistory) -> some View {
        let cores = container.cpus ?? 1
        let values = history.series(\.cpuPercent)
        let current = latest?.cpuPercent
        return StatCard(title: "CPU · \(cores) \(cores == 1 ? "core" : "cores") allocated", systemImage: "cpu", fillsHeight: true) {
            HStack(spacing: 14) {
                RingGauge(
                    fraction: (current ?? 0) / 100,
                    value: StatsFormat.percent(current),
                    caption: "CPU",
                    color: StatsPalette.cpu
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("Load · \(historySpan)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DotMatrixGraph(values: values, color: StatsPalette.cpu)
                    HStack {
                        Text("Peak \(StatsFormat.percent(values.max()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(StatsFormat.percent(current))
                            .fontWeight(.medium)
                            .monospacedDigit()
                    }
                    .frame(width: 178)
                }
            }
        }
    }

    private func memoryCard(_ history: ContainerStatsHistory) -> some View {
        let used = latest?.memoryBytes ?? 0
        let limit = latest?.memoryLimitBytes
        let percent = latest?.memoryPercent
        let title = limit.map { "Memory · \(StatsFormat.bytes($0)) limit" } ?? "Memory"
        return StatCard(title: title, systemImage: "memorychip", fillsHeight: true) {
            HStack(spacing: 14) {
                RingGauge(
                    fraction: (percent ?? 0) / 100,
                    value: StatsFormat.percent(percent),
                    caption: "of limit",
                    color: StatsPalette.memory
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("Usage · \(historySpan)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DotMatrixGraph(values: history.series(\.memoryPercent), color: StatsPalette.memory)
                    HStack {
                        Text("\(StatsFormat.bytes(used)) used")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let limit, limit >= used {
                            Text("\(StatsFormat.bytes(limit - used)) free")
                                .fontWeight(.medium)
                        }
                    }
                    .frame(width: 178)
                }
            }
        }
    }

    private func networkCard(_ history: ContainerStatsHistory) -> some View {
        let inbound = history.series(\.networkInRate)
        return StatCard(title: "Network", systemImage: "arrow.up.arrow.down", fillsHeight: true) {
            VStack(alignment: .leading, spacing: 6) {
                rateRow("In", systemImage: "arrow.down", color: StatsPalette.inbound, rate: latest?.networkInRate)
                DotMatrixGraph(values: Self.scaled(inbound), color: StatsPalette.inbound)
                rateRow("Out", systemImage: "arrow.up", color: StatsPalette.outbound, rate: latest?.networkOutRate)
                if let totalIn = history.networkInTotal, let totalOut = history.networkOutTotal {
                    HStack {
                        Text("Total")
                        Spacer()
                        Text("\(StatsFormat.bytes(totalIn)) in · \(StatsFormat.bytes(totalOut)) out")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func diskCard(_ history: ContainerStatsHistory) -> some View {
        // Bars are relative to the busiest moment of the last minute.
        let reads = history.series(\.diskReadRate)
        let writes = history.series(\.diskWriteRate)
        let scale = max(reads.max() ?? 0, writes.max() ?? 0, 1)
        let read = latest?.diskReadRate ?? 0
        let write = latest?.diskWriteRate ?? 0
        return StatCard(title: "Disk I/O", systemImage: "internaldrive", fillsHeight: true) {
            VStack(alignment: .leading, spacing: 6) {
                labeledRate("Read", rate: read)
                CapsuleBar(fraction: read / scale, color: StatsPalette.inbound)
                    .padding(.bottom, 4)
                labeledRate("Write", rate: write)
                CapsuleBar(fraction: write / scale, color: StatsPalette.outbound)
                    .padding(.bottom, 4)
                HStack {
                    Label("Processes", systemImage: "square.stack.3d.up")
                    Spacer()
                    Text(latest?.processCount.map(String.init) ?? "–")
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Helpers

    private func rateRow(_ title: String, systemImage: String, color: Color, rate: Double?) -> some View {
        HStack {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(color)
            }
            Spacer()
            Text(StatsFormat.rate(rate))
                .fontWeight(.medium)
                .monospacedDigit()
        }
    }

    private func labeledRate(_ title: String, rate: Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(StatsFormat.rate(rate))
                .fontWeight(.medium)
                .monospacedDigit()
        }
    }

    /// Rates as a share (0–100) of the largest in the window, so the grid uses its height.
    nonisolated static func scaled(_ values: [Double]) -> [Double] {
        let peak = values.max() ?? 0
        guard peak > 0 else { return values.map { _ in 0 } }
        return values.map { $0 / peak * 100 }
    }
}
