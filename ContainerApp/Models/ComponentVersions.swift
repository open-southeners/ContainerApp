import Foundation

/// Versions of the installed container system's parts, for the About window.
/// Each is nil when it can't be read: the system is stopped, or the part isn't installed.
struct ContainerComponentVersions: Sendable, Equatable {
    /// `container-apiserver`, the container services the app talks to.
    var services: String?
    /// The `container` command-line tool.
    var cli: String?
    /// Containerization in the running system: the tag of its init image (`vminit`).
    var containerization: String?
    /// The default Linux kernel containers boot, e.g. `6.18.15-186`.
    var kernel: String?
    /// The image builder (`container-builder-shim`) the system uses.
    var builder: String?

    static let empty = ContainerComponentVersions()
}

/// Version numbers pulled out of command output, file names and image references.
enum VersionParsing {

    /// `1.7.1` from `container CLI version 1.7.1 (build: release, commit: …)` or
    /// `container-compose version 0.12.0`.
    static func version(fromVersionOutput output: String) -> String? {
        let words = output.split(whereSeparator: \.isWhitespace)
        guard let index = words.firstIndex(of: "version"), words.indices.contains(index + 1) else { return nil }
        return String(words[index + 1])
    }

    /// `0.54.0` from `ghcr.io/apple/containerization/vminit:0.54.0`; nil for an
    /// untagged or digest-only reference.
    static func tag(ofImageReference reference: String) -> String? {
        let withoutDigest = reference.split(separator: "@", maxSplits: 1).first.map(String.init) ?? reference
        let lastComponent = withoutDigest.split(separator: "/").last ?? Substring(withoutDigest)
        guard let colon = lastComponent.lastIndex(of: ":") else { return nil }
        let tag = lastComponent[lastComponent.index(after: colon)...]
        return tag.isEmpty ? nil : String(tag)
    }

    /// `6.18.15-186` from a kernel file named `vmlinux-6.18.15-186`.
    static func kernelVersion(fromFileName name: String) -> String? {
        for prefix in ["vmlinux-", "vmlinuz-", "Image-"] where name.hasPrefix(prefix) {
            let version = name.dropFirst(prefix.count)
            return version.isEmpty ? nil : String(version)
        }
        return nil
    }
}

/// Versions of the Swift packages built into the app, read from the bundled
/// `ThirdPartyNotices.txt`, which is regenerated whenever they change.
struct LinkedPackageVersions: Sendable, Equatable {
    /// `apple/container`, whose client the app uses to reach the container services.
    var containerClient: String?
    /// `apple/containerization`.
    var containerization: String?

    static func load(bundle: Bundle = .main) -> LinkedPackageVersions {
        guard let url = bundle.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return LinkedPackageVersions() }
        return parse(notices: text)
    }

    /// Reads lines like `https://github.com/apple/container — version 1.7.1`.
    static func parse(notices: String) -> LinkedPackageVersions {
        var versions = LinkedPackageVersions()
        for line in notices.split(separator: "\n") where line.hasPrefix("https://github.com/apple/") {
            let parts = line.components(separatedBy: " — version ")
            guard parts.count == 2 else { continue }
            let version = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0] {
            case "https://github.com/apple/container": versions.containerClient = version
            case "https://github.com/apple/containerization": versions.containerization = version
            default: break
            }
        }
        return versions
    }
}
