import Foundation

/// What an image's registry said about its tag, for the image as it was when asked.
struct ImageUpdateCheck: Hashable, Sendable {
    enum Outcome: Hashable, Sendable {
        /// The tag still points at the image this Mac has.
        case upToDate
        /// The tag now points at another image: pulling it again gets the new one.
        case updateAvailable
        /// The registry couldn't be asked or didn't know the tag; why, for the detail panel.
        case unavailable(String)
    }

    /// The local image's digest the check compared against. A check is only about
    /// that image: once the tag is pulled again (or rebuilt) it no longer applies.
    let localDigest: String
    let outcome: Outcome
    let checkedAt: Date
}

/// How a container's image compares with the newest one this Mac knows of.
enum ContainerImageFreshness: Hashable, Sendable {
    /// Running the image its tag names here, and no newer one is known.
    case current
    /// The tag was pulled or built again after the container was created: recreating
    /// it uses the image this Mac already has.
    case newerImagePulled
    /// The registry has a newer image for the tag: recreating it pulls that first.
    case updateAvailable
}

/// Pure rules for image update checks and container freshness.
enum ImageUpdates {
    /// How often images are checked in the background. Registries don't count a
    /// manifest `HEAD` as a pull (Docker Hub's rate limit included), but publishers
    /// don't ship that often either.
    static let checkInterval: TimeInterval = 6 * 3600

    /// Whether a registry can be asked about the image: pulled (not built or loaded
    /// here, which only exists on this Mac), named by a tag rather than a digest (a
    /// digest never changes), and with a registry host.
    static func isCheckable(_ image: ImageSummary) -> Bool {
        guard !image.isBuiltLocally, image.tag != nil else { return false }
        return isCheckable(reference: image.reference)
    }

    static func isCheckable(reference: String) -> Bool {
        guard !reference.contains("@") else { return false }
        let parts = reference.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count > 1, let host = parts.first, let last = parts.last, last.contains(":") else {
            return false
        }
        return host.contains(".") || host.contains(":") || host == "localhost"
    }

    /// The registry's answer for `image`, or nil when there's none for the image as
    /// it is now.
    static func outcome(for image: ImageSummary, in checks: [String: ImageUpdateCheck]) -> ImageUpdateCheck.Outcome? {
        guard let check = checks[image.reference], check.localDigest == image.digest else { return nil }
        return check.outcome
    }

    /// Compares the image digest `container` was created from with the image its
    /// reference names on this Mac now, and that image with its registry. Without
    /// a recorded digest there's nothing to compare, so it counts as current.
    static func freshness(
        of container: ContainerSummary, images: [ImageSummary], checks: [String: ImageUpdateCheck]
    ) -> ContainerImageFreshness {
        guard let reference = container.imageReference,
              let pinned = container.imageDigest,
              let image = images.first(where: { $0.reference == reference })
        else { return .current }
        if pinned != image.digest { return .newerImagePulled }
        if outcome(for: image, in: checks) == .updateAvailable { return .updateAvailable }
        return .current
    }

    static func isCheckDue(lastCheck: Date?, now: Date, interval: TimeInterval = checkInterval) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval
    }
}

/// A container being recreated from its own settings with the newest image.
struct ContainerRecreation: Identifiable, Sendable, Hashable {
    enum Phase: String, Sendable, Hashable {
        case pulling = "Pulling the image"
        case preparing = "Preparing the image"
        case stopping = "Stopping the container"
        case replacing = "Replacing the container"
        case starting = "Starting the container"
    }

    let id: String
    var phase: Phase
    var progress: ImageTransferProgress?
}
