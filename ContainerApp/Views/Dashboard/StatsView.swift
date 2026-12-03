import SwiftUI

/// Stats view: one card with CPU and memory rings, a dotted history of the last
/// minute and the process count; another with network and disk rates. Fed by the view model's live poll.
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
                VStack(spacing: 10) {
                    usageCard(history)
                    trafficCard(history)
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

    /// CPU and memory side by side, with the process count.
    private func usageCard(_ history: ContainerStatsHistory) -> some View {
        StatCard(title: "CPU & Memory", systemImage: "cpu") {
            HStack {
                Label("Processes", systemImage: "square.stack.3d.up")
                Text(latest?.processCount.map(String.init) ?? "–")
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } content: {
            HStack(alignment: .top, spacing: 0) {
                cpuHalf(history)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().padding(.horizontal, 14)
                memoryHalf(history)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Network and disk I/O side by side.
    private func trafficCard(_ history: ContainerStatsHistory) -> some View {
        StatCard(title: "Network & Disk I/O", systemImage: "arrow.up.arrow.down") {
            HStack(alignment: .top, spacing: 0) {
                networkHalf(history)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().padding(.horizontal, 14)
                diskHalf(history)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Halves

    private func cpuHalf(_ history: ContainerStatsHistory) -> some View {
        let cores = container.cpus ?? 1
        let values = history.series(\.cpuPercent)
        let current = latest?.cpuPercent
        return VStack(alignment: .leading, spacing: 8) {
            halfTitle("CPU · \(cores) \(cores == 1 ? "core" : "cores") allocated")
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

    private func memoryHalf(_ history: ContainerStatsHistory) -> some View {
        let used = latest?.memoryBytes ?? 0
        let limit = latest?.memoryLimitBytes
        let percent = latest?.memoryPercent
        return VStack(alignment: .leading, spacing: 8) {
            halfTitle(limit.map { "Memory · \(StatsFormat.bytes($0)) limit" } ?? "Memory")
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

    private func networkHalf(_ history: ContainerStatsHistory) -> some View {
        let inbound = history.series(\.networkInRate)
        return VStack(alignment: .leading, spacing: 6) {
            halfTitle("Network")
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

    private func diskHalf(_ history: ContainerStatsHistory) -> some View {
        // Bars are relative to the busiest moment of the last minute.
        let reads = history.series(\.diskReadRate)
        let writes = history.series(\.diskWriteRate)
        let scale = max(reads.max() ?? 0, writes.max() ?? 0, 1)
        let read = latest?.diskReadRate ?? 0
        let write = latest?.diskWriteRate ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            halfTitle("Disk I/O")
            labeledRate("Read", rate: read)
            CapsuleBar(fraction: read / scale, color: StatsPalette.inbound)
                .padding(.bottom, 4)
            labeledRate("Write", rate: write)
            CapsuleBar(fraction: write / scale, color: StatsPalette.outbound)
        }
    }

    // MARK: Helpers

    private func halfTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
    }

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
