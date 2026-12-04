import Foundation

/// Disk space the container system uses, per kind of resource (`container system df`).
struct DiskUsageSummary: Sendable, Hashable {
    struct Usage: Sendable, Hashable {
        /// How many there are.
        var count: Int
        /// How many are in use: running containers, images or volumes containers use.
        var active: Int
        var sizeBytes: Int64
        /// What pruning the unused ones would free.
        var reclaimableBytes: Int64

        /// `reclaimableBytes` as a share of `sizeBytes`, 0…1.
        var reclaimableFraction: Double {
            sizeBytes > 0 ? min(1, Double(reclaimableBytes) / Double(sizeBytes)) : 0
        }
    }

    var images: Usage
    var containers: Usage
    var volumes: Usage
    /// The folder the container system keeps its data in.
    var dataFolder: URL?

    var totalBytes: Int64 { images.sizeBytes + containers.sizeBytes + volumes.sizeBytes }
    var reclaimableBytes: Int64 {
        images.reclaimableBytes + containers.reclaimableBytes + volumes.reclaimableBytes
    }
}
