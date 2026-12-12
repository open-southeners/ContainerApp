import Foundation

/// What a prune removes.
enum PruneKind: Sendable, Hashable, Identifiable {
    /// Every stopped container (`container prune`).
    case stoppedContainers
    /// Volumes no container mounts (`container volume prune`).
    case unusedVolumes
    /// Networks no container attaches to, apart from the built-in one (`container network prune`).
    case unusedNetworks
    /// Untagged images (`container image prune`).
    case danglingImages
    /// Every image no container uses, tagged or not (`container image prune --all`).
    case unusedImages
    /// Everything at once: stopped containers, then the volumes and networks only
    /// they used along with the unused ones, then dangling images.
    case everything

    var id: Self { self }
}

/// The kind of thing a prune candidate is; also the order a prune deletes them in.
enum PruneCategory: Int, Sendable, Hashable, CaseIterable, Comparable {
    case containers
    case volumes
    case networks
    case images
    /// Unpacked copies of the platforms of an image this Mac doesn't run; the image stays.
    case platforms

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .containers: "Stopped containers"
        case .volumes: "Unused volumes"
        case .networks: "Unused networks"
        case .images: "Dangling images"
        case .platforms: "Other platforms"
        }
    }

    var systemImage: String {
        switch self {
        case .containers: "shippingbox"
        case .volumes: "cylinder"
        case .networks: "point.3.connected.trianglepath.dotted"
        case .images: "square.stack.3d.up"
        case .platforms: "cpu"
        }
    }

    /// "1 container", "3 volumes", "other platforms of 2 images".
    func count(_ value: Int) -> String {
        if self == .platforms { return "other platforms of " + PruneCategory.images.count(value) }
        let noun = switch self {
        case .containers: "container"
        case .volumes: "volume"
        case .networks: "network"
        case .images, .platforms: "image"
        }
        return value == 1 ? "1 \(noun)" : "\(value) \(noun)s"
    }
}

/// One container, volume or image a prune would delete, with the disk space it holds.
struct PruneCandidate: Identifiable, Hashable, Sendable {
    /// Container id, volume name, or image reference.
    let id: String
    let category: PruneCategory
    let name: String
    /// Secondary line: the container's image, the volume's users, the image's short digest.
    let detail: String?
    /// Bytes allocated on disk; `nil` when it couldn't be measured, and always for
    /// networks, which hold no disk space.
    let sizeBytes: Int64?
    /// For `.platforms`: the platforms whose unpacked copies go, e.g. `linux/amd64`.
    var platforms: [String] = []
    /// Containers that must be deleted first: a volume or network only stopped
    /// containers use is unused only once they're gone.
    var requires: Set<String> = []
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
    /// Networks don't count: they take no disk space.
    var hasUnmeasuredSizes: Bool {
        candidates.contains { $0.sizeBytes == nil && $0.category != .networks }
    }

    var isEmpty: Bool { candidates.isEmpty }

    /// The categories that have candidates, in deletion order.
    var categories: [PruneCategory] {
        PruneCategory.allCases.filter { category in candidates.contains { $0.category == category } }
    }

    func candidates(in category: PruneCategory) -> [PruneCandidate] {
        candidates.filter { $0.category == category }
    }

    /// The preview limited to `categories`. A candidate that needs containers
    /// deleted first is dropped when those containers aren't deleted.
    func including(_ categories: Set<PruneCategory>) -> PrunePreview {
        let kept = candidates.filter { categories.contains($0.category) }
        let deletedContainers = Set(kept.filter { $0.category == .containers }.map(\.id))
        return PrunePreview(kind: kind, candidates: kept.filter { $0.requires.isSubset(of: deletedContainers) })
    }
}

/// How many of each category a prune deleted, and the space that freed.
struct PruneResult: Sendable, Hashable {
    var containers = 0
    var volumes = 0
    var networks = 0
    var images = 0
    /// Images whose other platforms' unpacked copies were removed.
    var platformImages = 0
    var freedBytes: Int64 = 0

    var isEmpty: Bool { containers + volumes + networks + images + platformImages == 0 }

    /// e.g. "Deleted 2 containers, 1 volume and 1 image and freed 4.6 GB".
    var summary: String {
        let parts = [
            (PruneCategory.containers, containers), (.volumes, volumes), (.networks, networks), (.images, images),
            (.platforms, platformImages),
        ].filter { $0.1 > 0 }.map { $0.0.count($0.1) }
        let list: String
        switch parts.count {
        case 0: list = "nothing"
        case 1: list = parts[0]
        default: list = parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        }
        // Networks hold no disk space: don't claim "freed 0 B" for them alone.
        guard freedBytes > 0 || containers + volumes + images + platformImages > 0 else { return "Deleted \(list)" }
        return "Deleted \(list) and freed \(DiskSizeFormat.bytes(freedBytes))"
    }
}

enum DiskSizeFormat {
    /// Disk sizes the way Finder shows them, e.g. "6.2 GB"; "0 bytes" reads as "0 B".
    static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}
