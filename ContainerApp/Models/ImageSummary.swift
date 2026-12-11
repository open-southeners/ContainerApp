import Foundation

/// A UI-ready summary of a locally-available container image,
/// derived from one element of `container image list --format json`.
struct ImageSummary: Identifiable, Hashable, Sendable {
    /// Stable table identity across refreshes: the reference, because two tags of
    /// one image share a digest.
    let id: String

    /// Fully-qualified reference as returned by the CLI, e.g.
    /// `docker.io/library/alpine:latest`. Used for in-use cross-referencing
    /// against `ContainerSummary.imageReference`.
    let reference: String

    /// Human-readable image name: `docker.io/library/` prefix stripped,
    /// tag removed. E.g. `"alpine"` for `docker.io/library/alpine:latest`.
    let displayName: String

    /// Tag component of the reference, e.g. `"latest"`. `nil` when the
    /// reference contains no tag (digest-only or name-only refs).
    let tag: String?

    /// First 12 hex characters of the image index digest — shown where space is tight.
    let digestShort: String

    /// Parsed `configuration.creationDate`, or `nil` when absent or unparseable.
    var createdAt: Date?

    /// Sum of `variants[].size` in bytes — the real on-disk image weight.
    /// `nil` when the element has no `variants` array.
    ///
    /// - Important: `configuration.descriptor.size` is the manifest index size
    ///   (~9 KB); do **not** use that field for storage reporting.
    let sizeBytes: Int64?

    /// Architecture strings from each variant's `platform.architecture`,
    /// e.g. `["arm64"]`. May contain `"unknown"` for attestation shims.
    let architectures: [String]

    /// `true` when the view model has cross-referenced this image against the
    /// active container list. Never decoded from the CLI; set by the view model.
    var isInUse: Bool = false

    /// The image's full digest (`sha256:…`): what a container records when it's
    /// created from it.
    var digest: String = ""

    /// Built here or loaded from an archive, so no registry knows it: it carries the
    /// `com.apple.containerization.image.name` annotation those get.
    var isBuiltLocally = false
}

extension ImageSummary {
    /// Architectures shown in the UI, without the `"unknown"` attestation shims.
    var displayArchitectures: String {
        architectures.filter { $0 != "unknown" }.joined(separator: ", ")
    }

    /// `isInUse` as a sortable number (Bool isn't `Comparable`): 1 in use, 0 not.
    var inUseSortKey: Int { isInUse ? 1 : 0 }
}
