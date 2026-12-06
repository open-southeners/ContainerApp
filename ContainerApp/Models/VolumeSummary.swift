import Foundation

/// A named volume (`container volume list`), with its disk use and the containers
/// that mount it.
struct VolumeSummary: Identifiable, Hashable, Sendable {
    /// Volumes are identified by name.
    var id: String { name }
    let name: String
    /// Volume driver, e.g. `local`.
    let driver: String
    /// Filesystem of the volume's disk image, e.g. `ext4`.
    let format: String
    /// The volume's disk image on the host.
    let source: String
    var createdAt: Date?
    let labels: [String: String]
    /// Created for a container's unnamed `-v /path` mount; named by a UUID.
    let isAnonymous: Bool
    /// Bytes allocated on disk (the disk image is sparse, so this is what it holds);
    /// `nil` when it couldn't be measured.
    var sizeBytes: Int64?
    /// Ids of the containers that mount this volume, running or not.
    var usedBy: [String]

    var isInUse: Bool { !usedBy.isEmpty }

    /// `isInUse` as a sortable number (Bool isn't `Comparable`).
    var inUseSortKey: Int { usedBy.count }

    /// `sizeBytes` for sorting, unmeasured first.
    var sizeSortKey: Int64 { sizeBytes ?? -1 }

    /// `createdAt` for sorting, unknown first.
    var createdSortKey: Date { createdAt ?? .distantPast }
}
