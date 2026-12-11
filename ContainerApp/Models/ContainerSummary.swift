import Foundation

struct ContainerSummary: Identifiable, Hashable, Codable, Sendable {
    let id: String
    var name: String
    var image: String
    var state: ContainerState
    var status: String?
    var command: String?
    var createdAt: Date?
    var startedAt: Date?
    var ports: String?
    /// CPU cores allocated to the container; CPU percentages are shown as a share of these.
    var cpus: Int? = nil
    var cpuText: String?
    var memoryText: String?
    /// Raw values behind `cpuText` / `memoryText`, kept so the table can sort
    /// numerically. Filled from stats alongside the text; `nil` when unknown.
    var cpuPercent: Double? = nil
    var memoryUsageBytes: UInt64? = nil
    /// Raw fully-qualified image reference as reported by the CLI, e.g.
    /// `docker.io/library/alpine:latest`. Used for in-use cross-referencing
    /// with `ImageSummary.reference`. `nil` when the container has no image
    /// reference in its configuration. Unlike `image`, this field is **not**
    /// stripped of the `docker.io/library/` prefix.
    var imageReference: String? = nil
    /// Digest of the image the container was created from (`sha256:…`); a newer
    /// image under the same reference has another one.
    var imageDigest: String? = nil
}
