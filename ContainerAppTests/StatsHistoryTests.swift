import Foundation
import Testing
@testable import ContainerApp

@Suite("Stats history")
struct StatsHistoryTests {

    private func stats(
        _ id: String = "c1",
        cpu: Double? = nil,
        memory: UInt64? = nil,
        limit: UInt64? = nil,
        rx: UInt64? = nil,
        tx: UInt64? = nil,
        read: UInt64? = nil,
        write: UInt64? = nil
    ) -> ContainerStats {
        ContainerStats(
            id: id, name: nil, cpuPercent: cpu, cpuUsageUsec: nil,
            memoryUsageBytes: memory, memoryLimitBytes: limit,
            memoryText: nil, networkText: nil, blockIOText: nil,
            networkRxBytes: rx, networkTxBytes: tx,
            blockReadBytes: read, blockWriteBytes: write, processCount: 3
        )
    }

    @Test("Rates come from the change between samples; the first sample has none")
    func rates() {
        var history = ContainerStatsHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        history.record(stats(rx: 1_000, tx: 500, read: 0, write: 4_000), cpus: 1, at: t0)
        #expect(history.latest?.networkInRate == nil)

        history.record(stats(rx: 5_000, tx: 1_500, read: 2_000, write: 4_000), cpus: 1, at: t0.addingTimeInterval(2))
        let latest = try! #require(history.latest)
        #expect(latest.networkInRate == 2_000)
        #expect(latest.networkOutRate == 500)
        #expect(latest.diskReadRate == 1_000)
        #expect(latest.diskWriteRate == 0)
        #expect(history.networkInTotal == 5_000)
    }

    @Test("A counter that goes backwards (container restarted) gives no rate")
    func counterReset() {
        var history = ContainerStatsHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        history.record(stats(rx: 9_000), cpus: 1, at: t0)
        history.record(stats(rx: 100), cpus: 1, at: t0.addingTimeInterval(2))
        #expect(history.latest?.networkInRate == nil)
    }

    @Test("CPU is a share of the allocated cores, capped at 100")
    func cpuPerAllocatedCores() {
        var history = ContainerStatsHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        history.record(stats(cpu: 200), cpus: 4, at: t0)
        #expect(history.latest?.cpuPercent == 50)
        history.record(stats(cpu: 900), cpus: 4, at: t0.addingTimeInterval(2))
        #expect(history.latest?.cpuPercent == 100)
    }

    @Test("Memory percent is used over the limit")
    func memoryPercent() {
        var history = ContainerStatsHistory()
        history.record(stats(memory: 256, limit: 1_024), cpus: 1, at: Date())
        #expect(history.latest?.memoryPercent == 25)
    }

    @Test("Keeps only the newest samples")
    func capacity() {
        var history = ContainerStatsHistory()
        let t0 = Date(timeIntervalSince1970: 1_000)
        for index in 0..<(ContainerStatsHistory.capacity + 5) {
            history.record(stats(cpu: Double(index)), cpus: 1, at: t0.addingTimeInterval(Double(index) * 2))
        }
        #expect(history.samples.count == ContainerStatsHistory.capacity)
        #expect(history.samples.first?.cpuPercent == 5)
    }

    @Test("System CPU is summed core use over the Mac's cores")
    func systemCombine() {
        let combined = SystemStatsHistory.combine(
            [stats("a", cpu: 100, memory: 100, limit: 1_000), stats("b", cpu: 50, memory: 300, limit: 1_000), stats("c", memory: 50)],
            hostCores: 10
        )
        // 150 core-% over 10 cores; c has no CPU reading yet and adds nothing.
        #expect(combined.cpuPercent == 15)
        #expect(combined.memoryBytes == 450)
        #expect(combined.memoryAllocatedBytes == 2_000)
    }

    @Test("System memory is a share of the Mac's, with the allocated limits behind it")
    func systemMemory() {
        var history = SystemStatsHistory()
        #expect(history.memoryFraction == 0)
        history.record(cpuPercent: 5, memoryBytes: 2_000, memoryAllocatedBytes: 6_000, hostMemoryBytes: 8_000)
        #expect(history.memoryFraction == 0.25)
        #expect(history.memoryAllocatedFraction == 0.75)
        history.record(cpuPercent: 5, memoryBytes: 2_000, memoryAllocatedBytes: 20_000, hostMemoryBytes: 8_000)
        #expect(history.memoryAllocatedFraction == 1)
    }

    @Test("Dot grid lights at least one row for any load and never more than all")
    func litRows() {
        #expect(DotMatrixGraph.litRows(for: 0, rows: 8) == 0)
        #expect(DotMatrixGraph.litRows(for: 0.3, rows: 8) == 0)   // shows as 0%
        #expect(DotMatrixGraph.litRows(for: 1, rows: 8) == 1)
        #expect(DotMatrixGraph.litRows(for: 50, rows: 8) == 4)
        #expect(DotMatrixGraph.litRows(for: 150, rows: 8) == 8)
        #expect(DotMatrixGraph.litRows(for: 9, rows: 8, maximum: 25) == 3)
        #expect(DotMatrixGraph.litRows(for: 5, rows: 8, maximum: 0) == 0)
    }

    @Test("Menu bar CPU graphs share a scale with headroom over the peak")
    func cpuScale() {
        #expect(StatsScale.cpu(for: []) == 10)
        #expect(StatsScale.cpu(for: [2, 8]) == 10)
        #expect(StatsScale.cpu(for: [3, 9]) == 25)
        #expect(StatsScale.cpu(for: [30]) == 50)
        #expect(StatsScale.cpu(for: [45, 90]) == 100)
    }

    @Test("Rates scale to the window's peak")
    func scaledRates() {
        #expect(StatsView.scaledTogether([0, 5, 10], [0, 20]) == ([0, 25, 50], [0, 100]))
        #expect(StatsView.scaledTogether([0, 0], [0]) == ([0, 0], [0]))
    }
}
