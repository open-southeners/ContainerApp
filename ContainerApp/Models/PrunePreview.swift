import Foundation

/// What a prune removes.
enum PruneKind: Sendable, Hashable, Identifiable {
    /// Every stopped container (`container prune`).
    case stoppedContainers
    /// Untagged images (`container image prune`).
    case danglingImages

    var id: Self { self }
}

/// One container or image a prune would delete, with the disk space it holds.
struct PruneCandidate: Identifiable, Hashable, Sendable {
    /// Container id, or image reference.
    let id: String
    let name: String
    /// Secondary line: the container's image, or the image's short digest.
    let detail: String?
    /// Bytes allocated on disk; `nil` when it couldn't be measured.
    let sizeBytes: Int64?
}

/// What a prune would delete, measured before the user confirms it.
struct PrunePreview: Sendable, Hashable {
    let kind: PruneKind
    let candidates: [PruneCandidate]

    /// Sum of the sizes that could be measured.
    var totalBytes: Int64 {
        candidates.reduce(0) { $0 + ($1.sizeBytes ?? 0) }
    }

    /// `true` when some candidate's size is unknown, so the total is a lower bound.
    var hasUnmeasuredSizes: Bool {
        candidates.contains { $0.sizeBytes == nil }
    }

    var isEmpty: Bool { candidates.isEmpty }
}

enum DiskSizeFormat {
    /// Disk sizes the way Finder shows them, e.g. "6.2 GB"; "0 bytes" reads as "0 B".
    static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
