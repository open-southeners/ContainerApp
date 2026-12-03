import Foundation

/// `container image inspect <reference>`: the JSON it prints, plus the same data
/// as display values for the image's Overview and Environment views.
struct ImageInspection: Sendable, Equatable {
    let json: String
    let details: ImageDetails
}

/// Everything the image detail views show, mapped from the library's `ImageResource`
/// so views never import it.
struct ImageDetails: Hashable, Sendable {
    typealias KeyValue = ContainerDetails.KeyValue

    /// One platform the image can run on (attestation shims left out).
    struct Platform: Hashable, Sendable, Identifiable {
        /// e.g. `linux/arm64`.
        let name: String
        let digest: String
        let sizeBytes: Int64
        var id: String { digest }
    }

    /// Full digest of the image index, `sha256:…`.
    let digest: String
    let platforms: [Platform]

    /// The platform whose configuration the fields below come from: this Mac's
    /// architecture when the image has it, otherwise the first one.
    let configPlatform: String?
    let entrypoint: [String]
    let command: [String]
    let workingDirectory: String?
    let user: String?
    let stopSignal: String?
    let author: String?
    let layerCount: Int?
    let environment: [KeyValue]
    /// Sorted by key.
    let labels: [KeyValue]
}
