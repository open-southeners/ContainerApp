import ContainerAPIClient
import ContainerizationOCI
import Foundation

/// Which platforms of an image the app fetches, pushes and saves.
///
/// With no platform, the library fetches and unpacks every platform an image offers
/// (apple/container#83), so a multi-platform image takes several times the space this
/// Mac can use. The app fetches only the default platform instead, as Docker does and
/// as apple/container#913 plans for the CLI.
enum ImagePlatforms {
    /// `CONTAINER_DEFAULT_PLATFORM` when set, otherwise Linux on this Mac's architecture.
    static func preferred(environment: [String: String] = ProcessInfo.processInfo.environment) throws -> Platform {
        try DefaultPlatform.fromEnvironment(environment: environment) ?? .current
    }

    /// The platform to pull, given what the registry offers (nil when that's unknown).
    /// An image without the preferred platform is fetched for the one it has, which
    /// can still run (amd64 under Rosetta); one with several but not the preferred one
    /// is fetched whole, as before, and nil asks for that.
    static func pull(available: [Platform]?, preferred: Platform) -> Platform? {
        let runnable = (available ?? []).filter { $0.architecture != "unknown" }
        guard !runnable.isEmpty, !runnable.contains(preferred) else { return preferred }
        return runnable.count == 1 ? runnable[0] : nil
    }

    /// The platform to push or save: nil (all of them) when every platform the image
    /// lists is stored, else the preferred one if it's stored, else the first stored.
    /// Pushing or saving all would fail on a platform whose content was never fetched.
    static func transfer(listed: [Platform], stored: [Platform], preferred: Platform) -> Platform? {
        let listed = listed.filter { $0.architecture != "unknown" }
        let stored = stored.filter { $0.architecture != "unknown" }
        if listed.allSatisfy({ stored.contains($0) }) { return nil }
        return stored.contains(preferred) ? preferred : stored.first
    }
}

extension ClientImage {
    /// The image's platforms (in its index) and those whose manifest is stored here.
    func storedPlatforms() async throws -> (listed: [Platform], stored: [Platform]) {
        let listed = try await index().manifests.compactMap(\.platform)
        var stored: [Platform] = []
        for platform in listed where (try? await manifest(for: platform)) != nil {
            stored.append(platform)
        }
        return (listed, stored)
    }

    /// The platform `push` and `save` should name for this image.
    func transferPlatform() async throws -> Platform? {
        if let fromEnvironment = try DefaultPlatform.fromEnvironment() { return fromEnvironment }
        let (listed, stored) = try await storedPlatforms()
        return ImagePlatforms.transfer(listed: listed, stored: stored, preferred: try ImagePlatforms.preferred())
    }
}
