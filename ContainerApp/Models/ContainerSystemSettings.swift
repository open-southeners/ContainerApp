import Foundation

/// The container system's settings: the user's `config.toml` merged with the install's
/// and the built-in defaults, as the container system loads them when it starts. While
/// `hasUnappliedChanges`, the running system still uses the previous values.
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
        enum HomeMount: String, Sendable, Equatable, CaseIterable {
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
    /// so the system must be restarted for the edits to apply. The values above are
    /// the user's file, so they may not be in effect yet.
    var hasUnappliedChanges: Bool
}

// MARK: - Limits

extension ContainerSystemSettings {
    /// Most CPUs a container, the builder or a machine can get: this Mac's cores.
    static var hostCPUCount: Int { ProcessInfo.processInfo.processorCount }

    /// Most memory one can get: this Mac's installed memory.
    static var hostMemoryBytes: UInt64 { ProcessInfo.processInfo.physicalMemory }

    /// Memory sliders move in 256 MB steps.
    static let memoryStepBytes: UInt64 = 256 << 20

    /// Least memory a slider offers. `container` refuses less than 200 MB for a container.
    static let minimumMemoryBytes: UInt64 = 512 << 20

    /// The largest slider step that fits in this Mac's memory.
    static var maximumMemoryBytes: UInt64 {
        hostMemoryBytes / memoryStepBytes * memoryStepBytes
    }
}

// MARK: - Edits

/// One change to the user's `config.toml`.
enum SystemSettingEdit: Sendable, Equatable {
    case containerCPUs(Int)
    case containerMemory(bytes: UInt64)
    case builderCPUs(Int)
    case builderMemory(bytes: UInt64)
    case builderRosetta(Bool)
    case machineCPUs(Int)
    case machineMemory(bytes: UInt64)
    case machineHomeMount(ContainerSystemSettings.Machines.HomeMount)
    case machineNestedVirtualization(Bool)
    /// The local DNS domain new containers get a name in (`[dns] domain`).
    case localDNSDomain(String)

    /// The TOML table the key lives in.
    var section: String {
        switch self {
        case .containerCPUs, .containerMemory: "container"
        case .builderCPUs, .builderMemory, .builderRosetta: "build"
        case .machineCPUs, .machineMemory, .machineHomeMount, .machineNestedVirtualization: "machine"
        case .localDNSDomain: "dns"
        }
    }

    var key: String {
        switch self {
        case .containerCPUs, .builderCPUs, .machineCPUs: "cpus"
        case .containerMemory, .builderMemory, .machineMemory: "memory"
        case .builderRosetta: "rosetta"
        case .machineHomeMount: "homeMount"
        case .machineNestedVirtualization: "virtualization"
        case .localDNSDomain: "domain"
        }
    }

    /// The value as TOML, e.g. `4`, `true` or `"2gb"`.
    var tomlValue: String {
        switch self {
        case .containerCPUs(let cpus), .builderCPUs(let cpus), .machineCPUs(let cpus):
            "\(cpus)"
        case .containerMemory(let bytes), .builderMemory(let bytes), .machineMemory(let bytes):
            TOMLPatcher.string(Self.memorySize(bytes))
        case .builderRosetta(let on), .machineNestedVirtualization(let on):
            on ? "true" : "false"
        case .machineHomeMount(let mount):
            TOMLPatcher.string(mount.rawValue)
        case .localDNSDomain(let domain):
            TOMLPatcher.string(domain)
        }
    }

    /// Whether `settings` already holds this edit's value.
    func isApplied(in settings: ContainerSystemSettings) -> Bool {
        switch self {
        case .containerCPUs(let cpus): settings.containers.cpus == cpus
        case .containerMemory(let bytes): settings.containers.memoryBytes == bytes
        case .builderCPUs(let cpus): settings.builder.cpus == cpus
        case .builderMemory(let bytes): settings.builder.memoryBytes == bytes
        case .builderRosetta(let on): settings.builder.rosetta == on
        case .machineCPUs(let cpus): settings.machines.cpus == cpus
        case .machineMemory(let bytes): settings.machines.memoryBytes == bytes
        case .machineHomeMount(let mount): settings.machines.homeMount == mount
        case .machineNestedVirtualization(let on): settings.machines.nestedVirtualization == on
        case .localDNSDomain(let domain): settings.localDNSDomain == domain
        }
    }

    /// `config.toml`'s memory size format: whole gigabytes as `"2gb"`, otherwise
    /// megabytes as `"1536mb"` (rounded down to whole megabytes).
    static func memorySize(_ bytes: UInt64) -> String {
        let mib = bytes >> 20
        return mib % 1024 == 0 ? "\(mib / 1024)gb" : "\(mib)mb"
    }
}
