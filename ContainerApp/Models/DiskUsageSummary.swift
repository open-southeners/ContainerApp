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
    /// The size of the drive `dataFolder` is on, when it could be read.
    var volumeCapacityBytes: Int64?
    /// What's free on that drive (purgeable space counts as free, as in Finder).
    var volumeAvailableBytes: Int64? = nil

    var totalBytes: Int64 { images.sizeBytes + containers.sizeBytes + volumes.sizeBytes }
    var reclaimableBytes: Int64 {
        images.reclaimableBytes + containers.reclaimableBytes + volumes.reclaimableBytes
    }

    /// `totalBytes` as a share of the drive, 0…1; nil when its size is unknown.
    var volumeFraction: Double? {
        guard let volumeCapacityBytes, volumeCapacityBytes > 0 else { return nil }
        return min(1, Double(totalBytes) / Double(volumeCapacityBytes))
    }

    /// Everything stored on the drive, the container system's data included.
    var volumeUsedBytes: Int64? {
        guard let volumeCapacityBytes, let volumeAvailableBytes else { return nil }
        return max(0, volumeCapacityBytes - volumeAvailableBytes)
    }

    /// `volumeUsedBytes` as a share of the drive, 0…1; nil when either is unknown.
    var volumeUsedFraction: Double? {
        guard let volumeUsedBytes, let volumeCapacityBytes, volumeCapacityBytes > 0 else { return nil }
        return min(1, Double(volumeUsedBytes) / Double(volumeCapacityBytes))
    }

    /// The size of the drive holding `url` (or its nearest existing parent) and what's
    /// free on it.
    static func volumeSpace(at url: URL?) -> (capacity: Int64, available: Int64?)? {
        var folder = url
        while let current = folder {
            let keys: Set<URLResourceKey> = [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityForImportantUsageKey,
                .volumeAvailableCapacityKey,
            ]
            if let values = try? current.resourceValues(forKeys: keys),
               let capacity = values.volumeTotalCapacity {
                let available = values.volumeAvailableCapacityForImportantUsage
                    ?? values.volumeAvailableCapacity.map(Int64.init)
                return (Int64(capacity), available)
            }
            let parent = current.deletingLastPathComponent()
            folder = parent.path == current.path ? nil : parent
        }
        return nil
    }
}
