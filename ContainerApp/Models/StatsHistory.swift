import Foundation

/// One stats sample for one container, as the graphs plot it.
struct StatsSample: Hashable, Sendable {
    let time: Date
    /// CPU use as a share of the container's allocated cores, 0–100. `nil` on the first sample.
    var cpuPercent: Double?
    var memoryBytes: UInt64?
    var memoryLimitBytes: UInt64?
    /// Bytes per second since the previous sample; `nil` on the first sample.
    var networkInRate: Double?
    var networkOutRate: Double?
    var diskReadRate: Double?
    var diskWriteRate: Double?
    var processCount: UInt64?

    /// Memory use as a share of the limit, 0–100.
    var memoryPercent: Double? {
        guard let used = memoryBytes, let limit = memoryLimitBytes, limit > 0 else { return nil }
        return min(100, Double(used) / Double(limit) * 100)
    }
}

/// A container's recent stats samples, oldest first, plus the raw counters needed to
/// turn the next sample's cumulative totals into rates.
struct ContainerStatsHistory: Hashable, Sendable {
    /// How many samples are kept: 30 at the 2-second poll is the last minute.
    static let capacity = 30

    private(set) var samples: [StatsSample] = []
    /// Cumulative totals from the newest sample: network in/out, disk read/write.
    private(set) var lastNetworkIn: UInt64?
    private(set) var lastNetworkOut: UInt64?
    private(set) var lastDiskRead: UInt64?
    private(set) var lastDiskWrite: UInt64?
    private(set) var networkInTotal: UInt64?
    private(set) var networkOutTotal: UInt64?
    private(set) var diskReadTotal: UInt64?
    private(set) var diskWriteTotal: UInt64?

    var latest: StatsSample? { samples.last }

    /// Appends a sample built from `stats` taken at `time`. `cpuPercent` is the
    /// single-core percentage the view model already worked out; it's divided by
    /// `cpus` so 100 means every allocated core is busy.
    mutating func record(_ stats: ContainerStats, cpus: Int?, at time: Date) {
        let elapsed = latest.map { time.timeIntervalSince($0.time) } ?? 0

        func rate(_ current: UInt64?, _ previous: UInt64?) -> Double? {
            guard elapsed > 0, let current, let previous, current >= previous else { return nil }
            return Double(current - previous) / elapsed
        }

        var cpu = stats.cpuPercent
        if let value = cpu, let cpus, cpus > 0 {
            cpu = value / Double(cpus)
        }

        let sample = StatsSample(
            time: time,
            cpuPercent: cpu.map { min(100, max(0, $0)) },
            memoryBytes: stats.memoryUsageBytes,
            memoryLimitBytes: stats.memoryLimitBytes,
            networkInRate: rate(stats.networkRxBytes, lastNetworkIn),
            networkOutRate: rate(stats.networkTxBytes, lastNetworkOut),
            diskReadRate: rate(stats.blockReadBytes, lastDiskRead),
            diskWriteRate: rate(stats.blockWriteBytes, lastDiskWrite),
            processCount: stats.processCount
        )

        samples.append(sample)
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
        lastNetworkIn = stats.networkRxBytes
        lastNetworkOut = stats.networkTxBytes
        lastDiskRead = stats.blockReadBytes
        lastDiskWrite = stats.blockWriteBytes
        networkInTotal = stats.networkRxBytes
        networkOutTotal = stats.networkTxBytes
        diskReadTotal = stats.blockReadBytes
        diskWriteTotal = stats.blockWriteBytes
    }

    /// One value per sample, oldest first; missing values become 0.
    func series(_ value: (StatsSample) -> Double?) -> [Double] {
        samples.map { value($0) ?? 0 }
    }
}

/// CPU and memory across every running container, for the menu bar.
struct SystemStatsHistory: Hashable, Sendable {
    /// 48 columns at the 2-second poll is the last ~1.5 minutes.
    static let capacity = 48

    /// Combined CPU as a share of all running containers' allocated cores, 0–100.
    private(set) var cpuPercents: [Double] = []
    private(set) var memoryBytes: UInt64 = 0
    private(set) var memoryLimitBytes: UInt64 = 0

    var latestCPUPercent: Double? { cpuPercents.last }

    /// The CPU value the menu bar graphs treat as full height, so the menu bar line and
    /// the popover's grid share one scale.
    var cpuScale: Double { StatsScale.cpu(for: cpuPercents) }

    mutating func record(cpuPercent: Double, memoryBytes: UInt64, memoryLimitBytes: UInt64) {
        cpuPercents.append(min(100, max(0, cpuPercent)))
        if cpuPercents.count > Self.capacity {
            cpuPercents.removeFirst(cpuPercents.count - Self.capacity)
        }
        self.memoryBytes = memoryBytes
        self.memoryLimitBytes = memoryLimitBytes
    }

    mutating func reset() { self = SystemStatsHistory() }

    /// Builds one system sample from per-container stats. CPU is the summed core use
    /// over the summed allocated cores; containers without a CPU reading are skipped.
    nonisolated static func combine(
        _ stats: [ContainerStats],
        cpus: [String: Int]
    ) -> (cpuPercent: Double, memoryBytes: UInt64, memoryLimitBytes: UInt64) {
        var coreUse = 0.0
        var cores = 0
        var memory: UInt64 = 0
        var limit: UInt64 = 0
        for entry in stats {
            if let cpu = entry.cpuPercent {
                coreUse += cpu
                cores += cpus[entry.id] ?? 1
            }
            memory += entry.memoryUsageBytes ?? 0
            limit += entry.memoryLimitBytes ?? 0
        }
        let percent = cores > 0 ? coreUse / Double(cores) : 0
        return (percent, memory, limit)
    }
}
