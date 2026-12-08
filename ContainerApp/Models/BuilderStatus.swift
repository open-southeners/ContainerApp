import Foundation

/// The BuildKit builder container (`buildkit`) that `container build` runs in, as
/// `container builder status` shows it. Nil in the app means there is none yet: the
/// first build, or Start, creates it.
struct BuilderStatus: Sendable, Hashable {
    enum State: String, Sendable, Hashable {
        case running, stopped, stopping, unknown

        var displayName: String {
            switch self {
            case .running: "Running"
            case .stopped: "Stopped"
            case .stopping: "Stopping"
            case .unknown: "Unknown"
            }
        }
    }

    /// The builder's container id, the same in every installation.
    static let containerID = "buildkit"

    var state: State
    /// The builder image it runs, e.g. `ghcr.io/apple/container-builder-shim/builder:0.13.3`.
    var image: String
    var cpus: Int
    var memoryBytes: UInt64
    /// Its IPv4 address on the container network while it runs.
    var address: String?
    var startedAt: Date?
    /// Its image, CPUs or memory differ from the builder settings the running container
    /// system uses, so the next build (or Start) deletes and recreates it with them.
    var isOutdated = false

    /// e.g. "2 CPUs, 2 GB".
    var resourcesText: String {
        let memory = ByteCountFormatter.string(fromByteCount: Int64(clamping: memoryBytes), countStyle: .memory)
        return "\(cpus) \(cpus == 1 ? "CPU" : "CPUs"), \(memory)"
    }
}
