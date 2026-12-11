import Foundation

/// A registry this Mac is signed in to, as `container registry list` shows it: the
/// Keychain item the container system reads when it pulls from or pushes to that host.
struct RegistryLogin: Identifiable, Hashable, Sendable {
    /// The registry host as saved, e.g. `ghcr.io` or `localhost:5000`; Docker Hub is
    /// saved as `registry-1.docker.io`.
    let host: String
    let username: String
    let created: Date
    let modified: Date

    var id: String { host }

    /// The name to show: Docker Hub by name, every other registry by its host.
    var displayName: String {
        RegistryHost.isDockerHub(host) ? "Docker Hub" : host
    }
}

/// Registry host names, as `container registry login` takes them.
enum RegistryHost {
    /// Docker Hub's API host, which the CLI saves logins under (`docker.io` resolves to it).
    static let dockerHub = "registry-1.docker.io"

    static func isDockerHub(_ host: String) -> Bool {
        host == dockerHub || host == "docker.io"
    }

    /// Turns what someone typed or pasted into the host the CLI would save: drops
    /// spaces, an `https://` or `http://` prefix and any path, lowercases it, and maps
    /// `docker.io` to Docker Hub's API host. Nil when what's left isn't a valid host
    /// name (with an optional port), e.g. `ghcr.io`, `localhost:5000` or `[::1]:5000`.
    static func normalized(_ input: String) -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }
        if let slash = host.firstIndex(of: "/") {
            host = String(host[..<slash])
        }
        guard isValid(host) else { return nil }
        return host == "docker.io" ? dockerHub : host
    }

    /// The OCI reference grammar's domain part: DNS names or a bracketed IPv6 address,
    /// with an optional port (`RegistryResource.nameValid` in the container library).
    static func isValid(_ host: String) -> Bool {
        let component = "(?:[a-zA-Z0-9]|[a-zA-Z0-9][a-zA-Z0-9-]*[a-zA-Z0-9])"
        let domain = "\(component)(?:\\.\(component))*"
        let ipv6 = "\\[(?:[a-fA-F0-9:]+)\\]"
        let pattern = "^(?:\(domain)|\(ipv6))(?::[0-9]+)?$"
        return host.range(of: pattern, options: .regularExpression) != nil
    }
}
