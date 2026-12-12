import Foundation

/// One stats sample for one container, as the graphs plot it.
struct StatsSample: Hashable, Sendable {
    var time: Date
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
    ///
    /// `columns` is how many graph columns the sample fills (`LivePollPace.columns`):
    /// a poll that covers several columns' time repeats its sample, whose rates are
    /// averages over that time. A container's first sample always fills one.
    mutating func record(_ stats: ContainerStats, cpus: Int?, at time: Date, columns: Int = 1) {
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

        let count = samples.isEmpty ? 1 : max(1, columns)
        let step = elapsed / Double(count)
        for column in 1...count {
            var filled = sample
            filled.time = time.addingTimeInterval(-step * Double(count - column))
            samples.append(filled)
        }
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

    /// Combined CPU of the running containers as a share of this Mac's cores, 0–100.
    private(set) var cpuPercents: [Double] = []
    /// Memory the running containers use.
    private(set) var memoryBytes: UInt64 = 0
    /// The running containers' memory limits added up: what they may grow to, which
    /// isn't set aside up front and can exceed the Mac's memory.
    private(set) var memoryAllocatedBytes: UInt64 = 0
    /// This Mac's physical memory.
    private(set) var hostMemoryBytes: UInt64 = 0

    var latestCPUPercent: Double? { cpuPercents.last }

    /// `memoryBytes` as a share of the Mac's memory, 0…1.
    var memoryFraction: Double {
        hostMemoryBytes > 0 ? min(1, Double(memoryBytes) / Double(hostMemoryBytes)) : 0
    }

    /// `memoryAllocatedBytes` as a share of the Mac's memory, 0…1.
    var memoryAllocatedFraction: Double {
        hostMemoryBytes > 0 ? min(1, Double(memoryAllocatedBytes) / Double(hostMemoryBytes)) : 0
    }

    /// The CPU value the menu bar graphs treat as full height, so the menu bar line and
    /// the popover's grid share one scale.
    var cpuScale: Double { StatsScale.cpu(for: cpuPercents) }

    /// `columns` is how many graph columns the sample fills, as for a container's history.
    mutating func record(
        cpuPercent: Double, memoryBytes: UInt64, memoryAllocatedBytes: UInt64, hostMemoryBytes: UInt64,
        columns: Int = 1
    ) {
        let count = cpuPercents.isEmpty ? 1 : max(1, columns)
        cpuPercents.append(contentsOf: Array(repeating: min(100, max(0, cpuPercent)), count: count))
        if cpuPercents.count > Self.capacity {
            cpuPercents.removeFirst(cpuPercents.count - Self.capacity)
        }
        self.memoryBytes = memoryBytes
        self.memoryAllocatedBytes = memoryAllocatedBytes
        self.hostMemoryBytes = hostMemoryBytes
    }

    mutating func reset() { self = SystemStatsHistory() }

    /// Builds one system sample from per-container stats. CPU is the summed core use
    /// over the Mac's cores (containers without a CPU reading yet add nothing); memory
    /// is what they use and what their limits add up to.
    nonisolated static func combine(
        _ stats: [ContainerStats],
        hostCores: Int
    ) -> (cpuPercent: Double, memoryBytes: UInt64, memoryAllocatedBytes: UInt64) {
        var coreUse = 0.0
        var memory: UInt64 = 0
        var limit: UInt64 = 0
        for entry in stats {
            coreUse += entry.cpuPercent ?? 0
            memory += entry.memoryUsageBytes ?? 0
            limit += entry.memoryLimitBytes ?? 0
        }
        let percent = hostCores > 0 ? coreUse / Double(hostCores) : 0
        return (percent, memory, limit)
    }
}

/// The Mac's own CPU cores and memory, which the menu bar's system figures are
/// measured against.
struct HostHardware: Sendable, Hashable {
    var cores: Int
    var memoryBytes: UInt64

    static let current = HostHardware(
        cores: ProcessInfo.processInfo.activeProcessorCount,
        memoryBytes: ProcessInfo.processInfo.physicalMemory
    )
}
