struct ContainerStats: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String?
    var cpuPercent: Double?
    var cpuUsageUsec: Int64?
    var memoryUsageBytes: UInt64?
    var memoryLimitBytes: UInt64?
    var memoryText: String?
    var networkText: String?
    var blockIOText: String?
    /// Raw cumulative counters, for rates and history. `nil` when not reported.
    var networkRxBytes: UInt64? = nil
    var networkTxBytes: UInt64? = nil
    var blockReadBytes: UInt64? = nil
    var blockWriteBytes: UInt64? = nil
    var processCount: UInt64? = nil
}
