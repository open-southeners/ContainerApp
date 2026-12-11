import ContainerAPIClient
import ContainerPersistence
import ContainerizationOCI
import ContainerResource
import Foundation

// MARK: - Mapping from Apple's ContainerResource types to the flat UI models
//
// `ContainerAPIRuntime` receives the same Codable types the `container` CLI renders
// as JSON (`ManagedContainer`, `ContainerStats`, `ImageResource`), so the captured
// CLI output in `Fixtures/` still decodes into them and backs the mapping tests.

// MARK: - ByteCountFormatter helper

private func formattedBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
    formatter.countStyle = .binary
    return formatter.string(fromByteCount: bytes)
}

private func formattedBytes(_ bytes: UInt64) -> String {
    formattedBytes(Int64(clamping: bytes))
}

// MARK: - Mapping: ManagedContainer → ContainerSummary

extension ManagedContainer {
    func toContainerSummary() -> ContainerSummary {
        // Image: strip the well-known docker.io/library/ prefix; keep other registries verbatim.
        let rawReference = configuration.image.reference
        let image: String
        if rawReference.isEmpty {
            image = "(unknown)"
        } else if rawReference.hasPrefix("docker.io/library/") {
            image = String(rawReference.dropFirst("docker.io/library/".count))
        } else {
            image = rawReference
        }

        // `stopping` (and any future runtime state) has no UI counterpart → .unknown
        let state = ContainerState(rawValue: status.state.rawValue) ?? .unknown

        // Command: executable + arguments joined with spaces
        let process = configuration.initProcess
        let command = process.executable.isEmpty
            ? nil
            : ([process.executable] + process.arguments).joined(separator: " ")

        let ports = formattedPorts.isEmpty ? nil : formattedPorts.joined(separator: ", ")

        return ContainerSummary(
            id: id,
            name: id,           // Containers have no separate name field; id is the name
            image: image,
            state: state,
            status: state.displayName,
            command: command,
            createdAt: configuration.creationDate,
            startedAt: status.startedDate,
            ports: ports,
            cpus: configuration.resources.cpus,
            cpuText: nil,       // Filled from stats by the view model later
            memoryText: nil,    // Filled from stats by the view model later
            imageReference: rawReference.isEmpty ? nil : rawReference,
            imageDigest: configuration.image.digest.isEmpty ? nil : configuration.image.digest
        )
    }
}

// MARK: - Mapping: ManagedContainer → ContainerDetails

extension ManagedContainer {
    var publishedPortDetails: [ContainerDetails.PublishedPort] {
        configuration.publishedPorts.map { entry in
            ContainerDetails.PublishedPort(
                hostAddress: "\(entry.hostAddress)",
                hostPort: entry.hostPort,
                containerPort: entry.containerPort,
                proto: entry.proto.rawValue,
                count: entry.count
            )
        }
    }

    /// Published ports as "hostPort->containerPort/proto"; the host address is
    /// omitted for "0.0.0.0" and included for any other bind address.
    var formattedPorts: [String] {
        publishedPortDetails.map(\.text)
    }

    func toContainerDetails() -> ContainerDetails {
        let config = configuration
        let process = config.initProcess

        var platform = "\(config.platform.os)/\(config.platform.architecture)"
        if let variant = config.platform.variant, !variant.isEmpty {
            platform += "/\(variant)"
        }

        // Configured networks, with live addresses from the runtime status when running.
        let attachments = Dictionary(
            status.networks.map { ($0.network, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var networks = config.networks.map { network in
            var entry = ContainerDetails.Network(name: network.network, hostname: network.options.hostname)
            entry.macAddress = network.options.macAddress.map { "\($0)" }
            entry.mtu = network.options.mtu
            if let attachment = attachments[network.network] {
                entry.ipv4Address = "\(attachment.ipv4Address)"
                entry.ipv4Gateway = "\(attachment.ipv4Gateway)"
                entry.ipv6Address = attachment.ipv6Address.map { "\($0)" }
                entry.macAddress = attachment.macAddress.map { "\($0)" } ?? entry.macAddress
                entry.mtu = attachment.mtu ?? entry.mtu
            }
            return entry
        }
        // Attachments the configuration doesn't list (shouldn't happen, but don't hide them).
        let configured = Set(config.networks.map(\.network))
        for attachment in status.networks where !configured.contains(attachment.network) {
            networks.append(ContainerDetails.Network(
                name: attachment.network,
                hostname: attachment.hostname,
                ipv4Address: "\(attachment.ipv4Address)",
                ipv4Gateway: "\(attachment.ipv4Gateway)",
                ipv6Address: attachment.ipv6Address.map { "\($0)" },
                macAddress: attachment.macAddress.map { "\($0)" },
                mtu: attachment.mtu
            ))
        }

        let mounts = config.mounts.map { mount in
            let kind: String
            switch mount.type {
            case .volume: kind = "volume"
            case .virtiofs: kind = "bind"
            case .tmpfs: kind = "tmpfs"
            case .block: kind = "block"
            }
            return ContainerDetails.Mount(
                kind: kind,
                source: mount.volumeName ?? mount.source,
                destination: mount.destination,
                options: mount.options
            )
        }

        let dns = config.dns.map {
            ContainerDetails.DNS(
                nameservers: $0.nameservers,
                domain: $0.domain,
                searchDomains: $0.searchDomains,
                options: $0.options
            )
        }

        return ContainerDetails(
            imageReference: config.image.reference,
            imageDigest: config.image.digest,
            platform: platform,
            runtimeHandler: config.runtimeHandler,
            executable: process.executable,
            arguments: process.arguments,
            workingDirectory: process.workingDirectory,
            user: process.user.description,
            terminal: process.terminal,
            stopSignal: config.stopSignal,
            environment: ContainerDetails.keyValues(fromEnvironment: process.environment),
            cpus: config.resources.cpus,
            memoryBytes: config.resources.memoryInBytes,
            storageBytes: config.resources.storage,
            networks: networks,
            dns: dns,
            publishedPorts: publishedPortDetails,
            publishedSockets: config.publishedSockets.map { "\($0.hostPath) -> \($0.containerPath)" },
            mounts: mounts,
            readOnlyRootFilesystem: config.readOnly,
            labels: config.labels
                .map { ContainerDetails.KeyValue(key: $0.key, value: $0.value) }
                .sorted { $0.key < $1.key },
            rosetta: config.rosetta,
            ssh: config.ssh,
            virtualization: config.virtualization,
            useInit: config.useInit,
            capabilitiesAdded: config.capAdd,
            capabilitiesDropped: config.capDrop
        )
    }
}

// MARK: - Mapping: ContainerResource.ContainerStats → ContainerStats

extension ContainerResource.ContainerStats {
    func toContainerStats() -> ContainerApp.ContainerStats {
        // Memory text: "usage / limit"
        let memoryText: String?
        if let usage = memoryUsageBytes, let limit = memoryLimitBytes {
            memoryText = "\(formattedBytes(usage)) / \(formattedBytes(limit))"
        } else if let usage = memoryUsageBytes {
            memoryText = formattedBytes(usage)
        } else {
            memoryText = nil
        }

        // Network text: "↓ rx / ↑ tx"
        let networkText: String?
        if let rx = networkRxBytes, let tx = networkTxBytes {
            networkText = "↓ \(formattedBytes(rx)) / ↑ \(formattedBytes(tx))"
        } else {
            networkText = nil
        }

        // Block I/O text: "read R / written W"
        let blockIOText: String?
        if let read = blockReadBytes, let write = blockWriteBytes {
            blockIOText = "read \(formattedBytes(read)) / written \(formattedBytes(write))"
        } else {
            blockIOText = nil
        }

        return ContainerApp.ContainerStats(
            id: id,
            name: nil,
            cpuPercent: nil,            // Computed from two samples by the view model
            cpuUsageUsec: cpuUsageUsec.map { Int64(clamping: $0) },  // Cumulative, for delta computation
            memoryUsageBytes: memoryUsageBytes,
            memoryLimitBytes: memoryLimitBytes,
            memoryText: memoryText,
            networkText: networkText,
            blockIOText: blockIOText,
            networkRxBytes: networkRxBytes,
            networkTxBytes: networkTxBytes,
            blockReadBytes: blockReadBytes,
            blockWriteBytes: blockWriteBytes,
            processCount: numProcesses
        )
    }
}

// MARK: - Name/tag parsing helpers

/// Splits a fully-qualified image reference into `(nameWithoutTag, tag)`.
///
/// The split point is the last `:` **after** the last `/`, so port numbers in
/// registry hosts (`registry:5000/foo`) are not mangled:
/// - `docker.io/library/alpine:latest` → `("docker.io/library/alpine", "latest")`
/// - `registry:5000/foo`              → `("registry:5000/foo", nil)`
/// - `registry:5000/app:v1`           → `("registry:5000/app", "v1")`
func splitImageReference(_ reference: String) -> (name: String, tag: String?) {
    // Find the last path separator so we only look for `:` after it.
    let lastSlashIdx = reference.lastIndex(of: "/") ?? reference.startIndex
    let afterLastSlash = reference[lastSlashIdx...]
    guard let colonIdx = afterLastSlash.lastIndex(of: ":") else {
        return (reference, nil)
    }
    let name = String(reference[reference.startIndex..<colonIdx])
    let tag  = String(reference[reference.index(after: colonIdx)...])
    return (name, tag.isEmpty ? nil : tag)
}

/// Strips the `docker.io/library/` prefix for display, leaving other registries intact.
private func strippedDisplayName(from nameWithoutTag: String) -> String {
    let prefix = "docker.io/library/"
    if nameWithoutTag.hasPrefix(prefix) {
        return String(nameWithoutTag.dropFirst(prefix.count))
    }
    return nameWithoutTag
}

/// `true` when `reference` is one of the runtime's own images (the VM init filesystem
/// or the builder), which `container image list` hides and which must not be deleted.
///
/// Compares names without tags: the library's default configuration names the init
/// image of the version the app was built against, while the installed runtime may
/// use an older or newer tag of the same image.
func isInfrastructureImage(_ reference: String, infrastructureReferences: [String]) -> Bool {
    let name = splitImageReference(reference).name
    return infrastructureReferences.contains { splitImageReference($0).name == name }
}

// MARK: - Mapping: ImageResource → ImageSummary

extension ImageResource {
    func toImageSummary() -> ImageSummary {
        let reference = configuration.name
        let (nameWithoutTag, tag) = splitImageReference(reference)

        // The library reports the epoch when no variant carries a creation date.
        let createdAt: Date? = configuration.creationDate.timeIntervalSince1970 > 0
            ? configuration.creationDate
            : nil

        // The reference, not the digest, identifies the row: tagging an image gives the
        // same digest a second name, and both rows must stay selectable.
        return ImageSummary(
            id: reference,
            reference: reference,
            displayName: strippedDisplayName(from: nameWithoutTag),
            tag: tag,
            digestShort: String(id.prefix(12)),
            createdAt: createdAt,
            // Real on-disk weight: index descriptor + config + layers, per variant.
            sizeBytes: variants.reduce(0) { $0 + $1.size },
            architectures: variants.map { $0.platform.architecture },
            digest: configuration.descriptor.digest,
            isBuiltLocally: configuration.descriptor.annotations?[AnnotationKeys.containerizationImageName] != nil
        )
    }
}

// MARK: - Mapping: ImageResource → ImageDetails

extension ImageResource {
    /// The architecture of this Mac, the one whose configuration the Overview shows.
    static var hostArchitecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "amd64"
        #endif
    }

    func toImageDetails(preferredArchitecture: String = hostArchitecture) -> ImageDetails {
        // Multi-arch images carry attestation shims with an "unknown" architecture.
        let runnable = variants.filter { $0.platform.architecture != "unknown" }
        let shown = runnable.first { $0.platform.architecture == preferredArchitecture } ?? runnable.first
        let config = shown?.config.config
        return ImageDetails(
            digest: configuration.descriptor.digest,
            platforms: runnable.map {
                ImageDetails.Platform(name: $0.platform.description, digest: $0.digest, sizeBytes: $0.size)
            },
            configPlatform: shown?.platform.description,
            entrypoint: config?.entrypoint ?? [],
            command: config?.cmd ?? [],
            workingDirectory: config?.workingDir.flatMap { $0.isEmpty ? nil : $0 },
            user: config?.user.flatMap { $0.isEmpty ? nil : $0 },
            stopSignal: config?.stopSignal.flatMap { $0.isEmpty ? nil : $0 },
            author: shown?.config.author.flatMap { $0.isEmpty ? nil : $0 },
            layerCount: shown?.config.rootfs.diffIDs.count,
            environment: ContainerDetails.keyValues(fromEnvironment: config?.env ?? []),
            labels: (config?.labels ?? [:])
                .map { ImageDetails.KeyValue(key: $0.key, value: $0.value) }
                .sorted { $0.key < $1.key }
        )
    }
}

// MARK: - JSON rendering

/// Renders `value` the way `container inspect` / `container image inspect` print it:
/// pretty-printed, sorted keys, ISO 8601 dates, unescaped slashes.
func renderInspectJSON<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

// MARK: - System settings

extension ContainerSystemConfig {
    func toSystemSettings(configFileURL: URL, configFileExists: Bool, hasUnappliedChanges: Bool) -> ContainerSystemSettings {
        ContainerSystemSettings(
            containers: .init(
                cpus: container.cpus,
                memoryBytes: container.memory.toUInt64(unit: .bytes),
                dnsDomain: container.dns?.domain,
                nameservers: container.dns?.nameservers ?? [],
                searchDomains: container.dns?.searchDomains ?? [],
                dnsOptions: container.dns?.options ?? []
            ),
            builder: .init(
                cpus: build.cpus,
                memoryBytes: build.memory.toUInt64(unit: .bytes),
                rosetta: build.rosetta,
                image: build.image
            ),
            machines: .init(
                cpus: machine.cpus,
                memoryBytes: machine.memory.toUInt64(unit: .bytes),
                homeMount: ContainerSystemSettings.Machines.HomeMount(rawValue: machine.homeMount.rawValue) ?? .readWrite,
                nestedVirtualization: machine.virtualization
            ),
            localDNSDomain: dns.domain,
            networkSubnet: network.subnet.map(String.init(describing:)),
            networkSubnetV6: network.subnetv6.map(String.init(describing:)),
            registryDomain: registry.domain,
            configFileURL: configFileURL,
            configFileExists: configFileExists,
            hasUnappliedChanges: hasUnappliedChanges
        )
    }
}

// MARK: - VolumeConfiguration → VolumeSummary

extension VolumeConfiguration {
    /// The volume as the Volumes page shows it; disk use and users come from the
    /// runtime, which measures and cross-references them.
    func toVolumeSummary(sizeBytes: Int64?, usedBy: [String]) -> VolumeSummary {
        VolumeSummary(
            name: name,
            driver: driver,
            format: format,
            source: source,
            // Volumes from before 1.0.0 may carry no date, which decodes as the epoch.
            createdAt: creationDate.timeIntervalSince1970 > 0 ? creationDate : nil,
            labels: labels,
            isAnonymous: isAnonymous,
            sizeBytes: sizeBytes,
            usedBy: usedBy.sorted()
        )
    }
}

// MARK: - NetworkResource → NetworkSummary

extension NetworkResource {
    /// The network as the Networks page shows it, with `members` from the containers
    /// whose configuration attaches them (running ones with their address).
    func toNetworkSummary(members: [NetworkSummary.Member]) -> NetworkSummary {
        NetworkSummary(
            name: name,
            mode: configuration.mode == .hostOnly ? .hostOnly : .nat,
            ipv4Subnet: status.ipv4Subnet.description,
            ipv4Gateway: status.ipv4Gateway.description,
            ipv6Subnet: status.ipv6Subnet?.description,
            // Networks from before 1.0.0 may carry no date, which decodes as the epoch.
            createdAt: creationDate.timeIntervalSince1970 > 0 ? creationDate : nil,
            labels: labels.dictionary,
            isBuiltin: isBuiltin,
            members: members.sorted { $0.containerID < $1.containerID }
        )
    }
}

// MARK: - Disk usage

extension DiskUsageStats {
    func toDiskUsageSummary(dataFolder: URL?) -> DiskUsageSummary {
        let space = DiskUsageSummary.volumeSpace(at: dataFolder)
        return DiskUsageSummary(
            images: images.toUsage(),
            containers: containers.toUsage(),
            volumes: volumes.toUsage(),
            dataFolder: dataFolder,
            volumeCapacityBytes: space?.capacity,
            volumeAvailableBytes: space?.available
        )
    }
}

extension ResourceUsage {
    func toUsage() -> DiskUsageSummary.Usage {
        DiskUsageSummary.Usage(
            count: total,
            active: active,
            sizeBytes: Int64(clamping: sizeInBytes),
            reclaimableBytes: Int64(clamping: reclaimable)
        )
    }
}
