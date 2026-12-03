import Foundation

/// What inspecting a container returns: the JSON `container inspect` prints (what
/// Copy JSON copies) and the same data as flat values for the Overview tab.
struct ContainerInspection: Hashable, Sendable {
    let json: String
    let details: ContainerDetails
}

/// A container's full configuration and runtime status, flattened for display.
/// Mapped from the library's `ManagedContainer`, so views never import it.
struct ContainerDetails: Hashable, Sendable {
    struct KeyValue: Hashable, Sendable, Identifiable {
        let key: String
        let value: String
        var id: String { key }
    }

    /// One network the container is attached to. The addresses come from the
    /// runtime status, so they're `nil` while the container isn't running.
    struct Network: Hashable, Sendable, Identifiable {
        let name: String
        let hostname: String
        var ipv4Address: String? = nil
        var ipv4Gateway: String? = nil
        var ipv6Address: String? = nil
        var macAddress: String? = nil
        var mtu: UInt32? = nil
        var id: String { name }
    }

    struct Mount: Hashable, Sendable, Identifiable {
        /// `volume`, `bind`, `tmpfs` or `block`.
        let kind: String
        let source: String
        let destination: String
        let options: [String]
        var id: String { destination }

        /// The folder on this Mac a bind mount shares; nil for other kinds.
        var hostURL: URL? {
            kind == "bind" && source.hasPrefix("/") ? URL(filePath: source, directoryHint: .isDirectory) : nil
        }
    }

    /// A port published on the host, e.g. `127.0.0.1:8080->80/tcp`.
    struct PublishedPort: Hashable, Sendable, Identifiable {
        /// The host address it listens on; `0.0.0.0` means every address.
        let hostAddress: String
        let hostPort: UInt16
        let containerPort: UInt16
        /// `tcp` or `udp`.
        let proto: String
        /// How many consecutive ports, starting at the ports above.
        var count: UInt16 = 1

        var id: String { text }

        /// `hostPort->containerPort/proto`, with the host address when it isn't
        /// `0.0.0.0`, and port ranges when `count` is more than one.
        var text: String {
            func range(_ start: UInt16) -> String {
                count > 1 ? "\(start)-\(Int(start) + Int(count) - 1)" : "\(start)"
            }
            let host = Self.listensEverywhere(hostAddress) ? range(hostPort) : "\(hostAddress):\(range(hostPort))"
            return "\(host)->\(range(containerPort))/\(proto)"
        }

        /// `http://` on this Mac at the host port, for TCP ports. A port published on
        /// every address opens at `localhost`.
        var browserURL: URL? {
            guard proto.lowercased() == "tcp" else { return nil }
            var host = Self.listensEverywhere(hostAddress) ? "localhost" : hostAddress
            if host.contains(":") { host = "[\(host)]" }
            return URL(string: "http://\(host):\(hostPort)")
        }

        private static func listensEverywhere(_ address: String) -> Bool {
            address.isEmpty || address == "0.0.0.0" || address == "::"
        }
    }

    struct DNS: Hashable, Sendable {
        let nameservers: [String]
        let domain: String?
        let searchDomains: [String]
        let options: [String]
    }

    // General
    var imageReference: String
    var imageDigest: String
    /// e.g. `linux/arm64`, with the variant appended when there is one.
    var platform: String
    var runtimeHandler: String

    // Process
    var executable: String
    var arguments: [String]
    var workingDirectory: String
    var user: String
    var terminal: Bool
    var stopSignal: String?
    var environment: [KeyValue]

    // Resources
    var cpus: Int
    var memoryBytes: UInt64
    var storageBytes: UInt64?

    // Network
    var networks: [Network]
    var dns: DNS?
    var publishedPorts: [PublishedPort]
    var publishedSockets: [String]

    // Storage
    var mounts: [Mount]
    var readOnlyRootFilesystem: Bool

    // Advanced
    var labels: [KeyValue]
    var rosetta: Bool
    var ssh: Bool
    var virtualization: Bool
    var useInit: Bool
    var capabilitiesAdded: [String]
    var capabilitiesDropped: [String]

    /// `192.168.66.4` from `192.168.66.4/24`: an address without its prefix length.
    nonisolated static func addressWithoutPrefix(_ address: String) -> String {
        address.split(separator: "/", maxSplits: 1).first.map(String.init) ?? address
    }

    /// The init process as one shell-like line, e.g. `sleep 600`.
    var command: String {
        ([executable] + arguments).joined(separator: " ")
    }

    /// Splits `KEY=value` strings at the first `=`; a bare `KEY` gets an empty value.
    nonisolated static func keyValues(fromEnvironment entries: [String]) -> [KeyValue] {
        entries.map { entry in
            guard let separator = entry.firstIndex(of: "=") else {
                return KeyValue(key: entry, value: "")
            }
            return KeyValue(
                key: String(entry[..<separator]),
                value: String(entry[entry.index(after: separator)...])
            )
        }
    }
}
