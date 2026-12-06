import Foundation

/// A container network (`container network list`), with the containers attached to it.
struct NetworkSummary: Identifiable, Hashable, Sendable {
    /// How containers on the network reach the outside.
    enum Mode: String, Sendable, Hashable {
        /// Containers reach the internet through the Mac (`nat`).
        case nat
        /// Containers reach only each other and the Mac (`container network create --internal`).
        case hostOnly

        var displayName: String {
            switch self {
            case .nat: "NAT"
            case .hostOnly: "Host only"
            }
        }
    }

    /// A container attached to the network, with its address while it runs.
    struct Member: Hashable, Sendable {
        let containerID: String
        /// e.g. `192.168.64.3`, without the prefix length; nil while stopped.
        let ipv4Address: String?
    }

    /// Networks are identified by name.
    var id: String { name }
    let name: String
    let mode: Mode
    /// The IPv4 subnet in use, e.g. `192.168.64.0/24`.
    let ipv4Subnet: String
    let ipv4Gateway: String
    let ipv6Subnet: String?
    var createdAt: Date?
    let labels: [String: String]
    /// The system's own network (`default`): it can't be deleted.
    let isBuiltin: Bool
    var members: [Member]

    var isInUse: Bool { !members.isEmpty }

    /// For sorting: how many containers use it.
    var memberCount: Int { members.count }

    /// `createdAt` for sorting, unknown first.
    var createdSortKey: Date { createdAt ?? .distantPast }
}
