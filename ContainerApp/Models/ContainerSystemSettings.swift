import Foundation

/// The container system's settings (`config.toml`) as the running system uses them:
/// the user's file merged with the system defaults and the built-in defaults, the
/// same values `container system property list` prints.
struct ContainerSystemSettings: Sendable, Equatable {

    /// Defaults for `container run` / `create` without `--cpus`, `--memory` or DNS flags.
    struct Containers: Sendable, Equatable {
        var cpus: Int
        var memoryBytes: UInt64
        var dnsDomain: String?
        var nameservers: [String]
        var searchDomains: [String]
        var dnsOptions: [String]
    }

    /// The VM `container build` runs in.
    struct Builder: Sendable, Equatable {
        var cpus: Int
        var memoryBytes: UInt64
        var rosetta: Bool
        var image: String
    }

    /// `container machine` defaults.
    struct Machines: Sendable, Equatable {
        enum HomeMount: String, Sendable, Equatable {
            case readWrite = "rw"
            case readOnly = "ro"
            case none

            var displayName: String {
                switch self {
                case .readWrite: "Read and write"
                case .readOnly: "Read only"
                case .none: "Not mounted"
                }
            }
        }

        var cpus: Int
        var memoryBytes: UInt64
        var homeMount: HomeMount
        var nestedVirtualization: Bool
    }

    var containers: Containers
    var builder: Builder
    var machines: Machines
    /// Local DNS domain appended to container names on the host (`[dns] domain`).
    var localDNSDomain: String?
    /// Default subnets for new networks; nil means the system picks one.
    var networkSubnet: String?
    var networkSubnetV6: String?
    /// Registry assumed for short image names, e.g. `docker.io`.
    var registryDomain: String

    /// The user's `config.toml`, where these settings are changed.
    var configFileURL: URL
    var configFileExists: Bool
    /// The user's file differs from the copy the running system loaded at start,
    /// so the system must be restarted for the edits to apply.
    var hasUnappliedChanges: Bool
}
