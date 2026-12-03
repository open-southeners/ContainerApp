import SwiftUI

/// Stats view: one card with CPU and memory rings, a dotted history of the last
/// minute and the process count; another with network and disk rates over their graphs. Fed by the view model's live poll.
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

    /// CPU and memory side by side.
    private func usageCard(_ history: ContainerStatsHistory) -> some View {
        StatCard(title: "CPU & Memory", systemImage: "cpu") {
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
            HStack(spacing: 14) {
                RingGauge(
                    fraction: (current ?? 0) / 100,
                    value: StatsFormat.percent(current),
                    caption: "of \(cores) \(cores == 1 ? "core" : "cores")",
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
            footer("Processes", latest?.processCount.map(String.init) ?? "–")
        }
    }

    private func memoryHalf(_ history: ContainerStatsHistory) -> some View {
        let used = latest?.memoryBytes ?? 0
        let limit = latest?.memoryLimitBytes
        let percent = latest?.memoryPercent
        return HStack(spacing: 14) {
            RingGauge(
                fraction: (percent ?? 0) / 100,
                value: StatsFormat.percent(percent),
                caption: limit.map { "of \(StatsFormat.bytes($0))" } ?? "of limit",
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

    private func networkHalf(_ history: ContainerStatsHistory) -> some View {
        let (inbound, outbound) = Self.scaledTogether(history.series(\.networkInRate), history.series(\.networkOutRate))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 16) {
                rateColumn(systemImage: "arrow.down", title: nil, help: "Network in",
                           rate: latest?.networkInRate, values: inbound, color: StatsPalette.inbound)
                rateColumn(systemImage: "arrow.up", title: nil, help: "Network out",
                           rate: latest?.networkOutRate, values: outbound, color: StatsPalette.outbound)
            }
            if let totalIn = history.networkInTotal, let totalOut = history.networkOutTotal {
                footer("Total", "\(StatsFormat.bytes(totalIn)) in · \(StatsFormat.bytes(totalOut)) out")
            }
        }
    }

    private func diskHalf(_ history: ContainerStatsHistory) -> some View {
        let (reads, writes) = Self.scaledTogether(history.series(\.diskReadRate), history.series(\.diskWriteRate))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 16) {
                rateColumn(systemImage: nil, title: "Disk read", help: "Disk read",
                           rate: latest?.diskReadRate, values: reads, color: StatsPalette.inbound)
                rateColumn(systemImage: nil, title: "Disk write", help: "Disk write",
                           rate: latest?.diskWriteRate, values: writes, color: StatsPalette.outbound)
            }
            if let totalRead = history.diskReadTotal, let totalWrite = history.diskWriteTotal {
                footer("Total", "\(StatsFormat.bytes(totalRead)) read · \(StatsFormat.bytes(totalWrite)) written")
            }
        }
    }

    // MARK: Helpers

    /// A rate over its graph of the last minute: an arrow or a short title, then the rate.
    private func rateColumn(systemImage: String?, title: String?, help: String,
                            rate: Double?, values: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .fontWeight(.semibold)
                        .foregroundStyle(color)
                }
                if let title {
                    Text(title)
                        .foregroundStyle(.secondary)
                }
                Text(StatsFormat.rate(rate))
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(help) \(StatsFormat.rate(rate))")
            .help(help)
            DotMatrixGraph(values: values, color: color)
        }
    }

    /// A caption line across the bottom of a half: a name on the left, its value on the right.
    private func footer(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// Two rate series as shares (0–100) of the larger peak of both, so their graphs
    /// use the height and stay comparable with each other.
    nonisolated static func scaledTogether(_ first: [Double], _ second: [Double]) -> ([Double], [Double]) {
        let peak = max(first.max() ?? 0, second.max() ?? 0)
        guard peak > 0 else { return (first.map { _ in 0 }, second.map { _ in 0 }) }
        return (first.map { $0 / peak * 100 }, second.map { $0 / peak * 100 })
    }
}
