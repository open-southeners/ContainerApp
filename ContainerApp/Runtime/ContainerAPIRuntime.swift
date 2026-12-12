import ContainerAPIClient
import ContainerBuild
import ContainerImagesServiceClient
import ContainerizationError
import ContainerizationExtras
import ContainerizationOCI
import ContainerPersistence
import ContainerResource
import ContainerizationOS
import Foundation
import Logging
import NIOPosix
import SystemPackage
import TerminalProgress

// MARK: - ContainerAPIRuntime

/// A `ContainerRuntime` that talks to the container system's `container-apiserver`
/// over XPC through Apple's `ContainerAPIClient` library — the same client the
/// `container` CLI is built on — instead of spawning the CLI and parsing its output.
///
/// Containers, images and stats are shared with the CLI and `container-compose`
/// because they all go through the same apiserver.  Starting and stopping the
/// system itself stays on the CLI (`ContainerSystemCLI`): that registers the
/// installed apiserver with launchd rather than calling it.
///
/// Error mapping: an XPC connection failure means the apiserver isn't registered,
/// which reads as `.systemNotRunning` when the CLI is installed and `.cliNotFound`
/// when it isn't; a `notFound` anywhere in the error's cause chain becomes
/// `.notFound(id:)`; everything else becomes `.requestFailed(message:)`.
final class ContainerAPIRuntime: ContainerRuntime {

    // MARK: Stored properties

    /// A new client, so a new XPC connection, for every use. A connection made once
    /// stays invalid for good after `container system stop`/`start` re-registers the
    /// apiserver with launchd, and every later call would read as "not running". The
    /// connection closes when the client is released, as `ClientHealthCheck` and the
    /// CLI (one process per command) do.
    var client: ContainerClient { ContainerClient() }
    private let systemCLI: ContainerSystemCLI
    /// Image rows already mapped, so listing images doesn't read each one again.
    let imageSummaries = ImageSummaryCache()

    // MARK: Init

    init(systemCLI: ContainerSystemCLI = ContainerSystemCLI()) {
        self.systemCLI = systemCLI
    }

    // MARK: - Error mapping

    /// Runs `body`, translating library errors into `ContainerRuntimeError`.
    /// Pass the `id` when the request targets a specific container or image so a
    /// "not found" can be reported as `.notFound(id:)`.
    func request<T>(id: String? = nil, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as ContainerRuntimeError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw await map(error, id: id)
        }
    }

    private func map(_ error: any Error, id: String?) async -> ContainerRuntimeError {
        switch Self.classify(error) {
        case .connectionFailed:
            // The apiserver isn't registered with launchd: stopped, or never installed.
            do {
                _ = try await systemCLI.resolvedBinaryURL()
                return .systemNotRunning
            } catch {
                return .cliNotFound
            }
        case .notFound(let message):
            if let id { return .notFound(id: id) }
            return .requestFailed(message: message)
        case .failed(let message):
            return .requestFailed(message: RegistryLoginErrors.withSignInHint(message))
        }
    }

    enum ErrorClass: Equatable {
        case connectionFailed
        case notFound(message: String)
        case failed(message: String)
    }

    /// Pure classification of a library error by walking its cause chain.
    /// The client wraps server-side errors (e.g. `notFound`) as the `cause` of a
    /// generic "failed to …" error, so the outermost code alone isn't enough.
    nonisolated static func classify(_ error: any Error) -> ErrorClass {
        var messages: [String] = []
        var isNotFound = false
        var current: (any Error)? = error
        while let next = current {
            guard let containerError = next as? ContainerizationError else {
                if case VolumeError.volumeNotFound = next { isNotFound = true }
                messages.append((next as? LocalizedError)?.errorDescription ?? String(describing: next))
                break
            }
            if containerError.isCode(.interrupted)
                || containerError.message.contains("XPC connection error")
            {
                return .connectionFailed
            }
            if containerError.isCode(.notFound) {
                isNotFound = true
            }
            messages.append(containerError.message)
            current = containerError.cause
        }
        let message = messages.joined(separator: ": ")
        return isNotFound ? .notFound(message: message) : .failed(message: message)
    }

    // MARK: - Helpers

    /// Containers backing `container machine` and the nodes of a `container cluster` are
    /// listed by the apiserver but hidden by every CLI command, which also refuses to
    /// stop or delete them; the app hides them the same way so it can't touch them.
    private func containerSnapshots(status: RuntimeStatus? = nil) async throws -> [ContainerSnapshot] {
        try await client.list(filters: ContainerListFilters(status: status).withoutPlugins([
            ResourcePluginValues.machine, ResourcePluginValues.cluster,
        ]))
    }

    private func snapshot(id: String) async throws -> ContainerSnapshot {
        guard let snapshot = try await client.list(filters: ContainerListFilters(ids: [id])).first else {
            throw ContainerRuntimeError.notFound(id: id)
        }
        return snapshot
    }

    /// The installed system's configuration (`config.toml` in the app root, then the
    /// install root), as the CLI loads it.  Used to normalize image references and
    /// to recognize the runtime's own images.
    func systemConfig() async throws -> ContainerSystemConfig {
        let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
        let appRoot = FilePath(health.appRoot.path(percentEncoded: false))
        let installRoot = FilePath(health.installRoot.path(percentEncoded: false))
        return try await ConfigurationLoader.load(configurationFiles: [
            ConfigurationLoader.configurationFile(in: appRoot, of: .appRoot),
            ConfigurationLoader.configurationFile(in: installRoot, of: .installRoot),
        ])
    }

    private func infrastructureReferences(_ config: ContainerSystemConfig) -> [String] {
        [config.vminit.image, config.build.image]
    }

    /// Images as `container image list` shows them: the runtime's own images hidden.
    private func userImages(_ config: ContainerSystemConfig) async throws -> [ClientImage] {
        let references = infrastructureReferences(config)
        return try await ClientImage.list().filter {
            !isInfrastructureImage($0.reference, infrastructureReferences: references)
        }
    }

    private func image(reference: String, config: ContainerSystemConfig) async throws -> ClientImage {
        let result = try await ClientImage.get(names: [reference], containerSystemConfig: config)
        guard let image = result.images.first else {
            throw ContainerRuntimeError.notFound(id: reference)
        }
        return image
    }

    /// Untagged images are stored under digest references (`name@sha256:…`), so
    /// this parses the reference rather than splitting on `:`.
    private static func hasTag(_ reference: String) -> Bool {
        guard let tag = try? ContainerizationOCI.Reference.parse(reference).tag else { return false }
        return !tag.isEmpty
    }

    // MARK: - ContainerRuntime

    func listContainers() async throws -> [ContainerSummary] {
        try await request {
            try await containerSnapshots().map { ManagedContainer($0).toContainerSummary() }
        }
    }

    /// The container rendered as `container inspect <id>` prints it, plus the same
    /// data mapped for the Overview tab.
    func inspect(id: String) async throws -> ContainerInspection {
        try await request(id: id) {
            let container = ManagedContainer(try await snapshot(id: id))
            return ContainerInspection(
                json: try renderInspectJSON([container]),
                details: container.toContainerDetails()
            )
        }
    }

    /// The container's stdio or boot log, read incrementally (`LogReader`).  The
    /// apiserver hands out fresh file handles on each call, so following is a poll.
    func readLog(id: String, source: LogSource, after offset: UInt64?, tail: Int) async throws -> LogChunk {
        try await request(id: id) {
            // [0] is the container's stdio log, [1] the VM boot log.
            let handles = try await client.logs(id: id)
            defer { handles.forEach { try? $0.close() } }
            let index = source == .output ? 0 : 1
            guard handles.indices.contains(index) else {
                return LogChunk(lines: [], offset: 0, restarted: offset != nil)
            }
            return try LogReader.read(handles[index], after: offset, tail: tail)
        }
    }

    /// Stats for one container, or for every running container when `id` is nil.
    /// A container that stops between listing and sampling is left out rather than
    /// failing the whole sample.
    func stats(id: String?) async throws -> [ContainerApp.ContainerStats] {
        try await request(id: id) {
            if let id {
                return [try await client.stats(id: id).toContainerStats()]
            }
            return await sampleStats(ids: try await containerSnapshots(status: .running).map(\.id))
        }
    }

    /// The container list and the stats of its running containers from one listing.
    /// The live poll reads both every 2 s, and listing decodes every container's whole
    /// configuration, so asking the apiserver twice doubled that work.
    func listContainersWithStats() async throws -> ContainerListWithStats {
        try await request {
            let snapshots = try await containerSnapshots()
            let running = snapshots.filter { $0.status == .running }.map(\.id)
            return ContainerListWithStats(
                containers: snapshots.map { ManagedContainer($0).toContainerSummary() },
                stats: await sampleStats(ids: running)
            )
        }
    }

    /// Samples the given containers together over one connection; one that stops
    /// before it is sampled is left out.
    private func sampleStats(ids: [String]) async -> [ContainerApp.ContainerStats] {
        guard !ids.isEmpty else { return [] }
        // `client` makes a connection each time it is read: read it once for the sample.
        let client = self.client
        return await withTaskGroup(of: ContainerApp.ContainerStats?.self) { group in
            for id in ids {
                group.addTask {
                    try? await client.stats(id: id).toContainerStats()
                }
            }
            var collected: [ContainerApp.ContainerStats] = []
            for await stats in group {
                if let stats { collected.append(stats) }
            }
            return collected
        }
    }

    /// Starts the container detached, like `container start <id>`: bootstraps its
    /// init process with no attached stdio, then starts it.
    func start(id: String) async throws {
        try await request(id: id) {
            let container = try await snapshot(id: id)
            guard container.status != .running else { return }

            for mount in container.configuration.mounts where mount.isVirtiofs {
                guard FileManager.default.fileExists(atPath: mount.source) else {
                    throw ContainerRuntimeError.requestFailed(
                        message: "mount source path '\(mount.source)' does not exist"
                    )
                }
            }

            do {
                let process = try await client.bootstrap(id: id, stdio: [nil, nil, nil])
                try await process.start()
            } catch {
                // Leave the container stopped rather than half-bootstrapped.
                try? await client.stop(id: id)
                throw error
            }
        }
    }

    /// Runs like `container run -d`: the request's fields go through the CLI's own flag
    /// types and `Utility.containerConfigFromFlags` (which fetches the image, kernel and
    /// init image, and creates named volumes it doesn't find), then the container is
    /// created, bootstrapped with no attached stdio and started. A container that fails
    /// to start is deleted again, as the CLI does.
    func runContainer(_ run: ContainerRunRequest, progress: @escaping ImageProgressHandler) async throws -> String {
        try await request(id: run.image) {
            let config = try await systemConfig()
            let log = Logger(label: "com.opensoutheners.ContainerApp.run")
            let id = Utility.createContainerID(name: run.name)
            guard ManagedContainer.nameValid(id) else {
                throw ContainerRuntimeError.requestFailed(message: "\(id) isn't a valid container name")
            }
            if (try? await client.get(id: id)) != nil {
                throw ContainerRuntimeError.requestFailed(message: "A container named \(id) already exists")
            }

            // Every flag type is made with its memberwise init: ArgumentParser exits the
            // process when a property of one made with plain `init()` is read.
            let process = Flags.Process(
                cwd: run.workingDirectory, env: run.environment, envFile: run.envFiles, gid: nil,
                interactive: false, tty: false, uid: nil, ulimits: run.ulimits, user: run.user
            )
            let management = Flags.Management(
                arch: nil, capAdd: run.capAdd, capDrop: run.capDrop, cidfile: "", detach: true,
                dns: Flags.DNS(
                    domain: run.dnsDomain, nameservers: run.dnsServers,
                    options: run.dnsOptions, searchDomains: run.dnsSearchDomains
                ),
                dnsDisabled: run.noDNS, entrypoint: run.entrypoint,
                initImage: nil, kernel: nil, kernelArgs: run.kernelArgs, labels: run.labels,
                maskedPaths: [], mounts: [], name: run.name, networks: run.networkSpecs,
                os: nil, platform: run.platform, publishPorts: run.publishedPorts,
                publishSockets: [], readOnly: run.readOnly, readonlyPaths: [],
                remove: run.removeWhenStopped, rosetta: run.rosetta, runtime: nil,
                ssh: run.forwardSSHAgent, shmSize: run.shmSize, tmpFs: run.tmpfs, useInit: run.useInit,
                virtualization: run.virtualization, volumes: run.volumes
            )
            try management.validate()

            let tracker = ProgressTracker(progress)
            await tracker.send([.description("Fetching image")])
            let (configuration, kernel, initImage) = try await Utility.containerConfigFromFlags(
                id: id, image: run.image, arguments: run.arguments,
                process: process, management: management,
                resource: Flags.Resource(cpus: run.cpus, memory: run.memory),
                registry: Flags.Registry(scheme: "https"),
                imageFetch: Flags.ImageFetch(maxConcurrentDownloads: 3),
                containerSystemConfig: config,
                progressUpdate: tracker.handler,
                log: log
            )

            await tracker.send([.description(run.startAfterCreate ? "Starting container" : "Creating container")])
            try await client.create(
                configuration: configuration,
                options: ContainerCreateOptions(autoRemove: run.removeWhenStopped),
                kernel: kernel,
                initImage: initImage
            )
            // Like `container create`: made, not started.
            guard run.startAfterCreate else { return id }
            do {
                var dynamicEnv: [String: String] = [:]
                if let socket = ProcessInfo.processInfo.environment["SSH_AUTH_SOCK"] {
                    dynamicEnv["SSH_AUTH_SOCK"] = socket
                }
                let started = try await client.bootstrap(id: id, stdio: [nil, nil, nil], dynamicEnv: dynamicEnv)
                try await started.start()
            } catch {
                try? await client.delete(id: id)
                throw error
            }
            return id
        }
    }

    /// Sends the stop signal and waits up to 5 seconds before killing,
    /// like `container stop <id>`.
    func stop(id: String) async throws {
        try await request(id: id) {
            try await client.stop(id: id, opts: .default)
        }
    }

    /// Sends `SIGKILL`, like `container kill <id>`.
    func kill(id: String) async throws {
        try await request(id: id) {
            try await client.kill(id: id, signal: "KILL")
        }
    }

    func delete(id: String) async throws {
        try await request(id: id) {
            try await client.delete(id: id, force: false)
        }
    }

    /// What a prune of `kind` would delete: stopped containers with the space their
    /// folder in the app root takes, volumes with their disk use, dangling images with
    /// their compressed size (the unpacked snapshots aren't counted, so the image total
    /// is a lower bound).
    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview {
        try await request {
            switch kind {
            case .stoppedContainers:
                return PrunePreview(kind: kind, candidates: try await stoppedContainerCandidates())
            case .unusedVolumes:
                return PrunePreview(kind: kind, candidates: try await volumeCandidates(deleting: []))
            case .unusedNetworks:
                return PrunePreview(kind: kind, candidates: try await networkCandidates(deleting: []))
            case .danglingImages:
                let images = try await danglingImageCandidates()
                return PrunePreview(kind: kind, candidates: images + (try await platformCandidates(keeping: images)))
            case .unusedImages:
                let images = try await unusedImageCandidates()
                return PrunePreview(kind: kind, candidates: images + (try await platformCandidates(keeping: images)))
            case .everything:
                let containers = try await stoppedContainerCandidates()
                let deleting = Set(containers.map(\.id))
                let volumes = try await volumeCandidates(deleting: deleting)
                let networks = try await networkCandidates(deleting: deleting)
                let images = try await danglingImageCandidates()
                let platforms = try await platformCandidates(keeping: images)
                return PrunePreview(kind: kind, candidates: containers + volumes + networks + images + platforms)
            }
        }
    }

    private func stoppedContainerCandidates() async throws -> [PruneCandidate] {
        let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
        let root = health.appRoot.appending(path: "containers", directoryHint: .isDirectory)
        let containers = try await containerSnapshots(status: .stopped)
            .map { ManagedContainer($0).toContainerSummary() }
        let sizes = await Self.allocatedSizes(of: containers.map(\.id), in: root)
        return containers.map {
            PruneCandidate(id: $0.id, category: .containers, name: $0.name, detail: $0.image, sizeBytes: sizes[$0.id])
        }
    }

    /// Volumes no container mounts, plus those only the `deleting` containers mount
    /// (which then require them to be deleted first).
    private func volumeCandidates(deleting containerIDs: Set<String>) async throws -> [PruneCandidate] {
        try await volumeSummaries().compactMap { volume in
            let users = Set(volume.usedBy)
            guard users.isSubset(of: containerIDs) else { return nil }
            let detail = users.isEmpty
                ? (volume.isAnonymous ? "Anonymous" : nil)
                : "Used by \(volume.usedBy.sorted().joined(separator: ", "))"
            return PruneCandidate(
                id: volume.name, category: .volumes, name: volume.name,
                detail: detail, sizeBytes: volume.sizeBytes, requires: users
            )
        }
    }

    /// Networks other than the built-in one that no container uses, plus those only
    /// the `deleting` containers use (which then require them to be deleted first).
    private func networkCandidates(deleting containerIDs: Set<String>) async throws -> [PruneCandidate] {
        try await networkSummaries().compactMap { network in
            let users = Set(network.members.map(\.containerID))
            guard !network.isBuiltin, users.isSubset(of: containerIDs) else { return nil }
            let detail = users.isEmpty
                ? network.ipv4Subnet
                : "Used by \(users.sorted().joined(separator: ", "))"
            return PruneCandidate(
                id: network.name, category: .networks, name: network.name,
                detail: detail, sizeBytes: nil, requires: users
            )
        }
    }

    private func danglingImageCandidates() async throws -> [PruneCandidate] {
        try await imageCandidates { image, _ in !Self.hasTag(image.reference) }
    }

    /// Images no container uses, running or not, like `container image prune --all`
    /// (which compares each container's image reference). The runtime's own images
    /// are left out.
    private func unusedImageCandidates() async throws -> [PruneCandidate] {
        let inUse = Set(try await client.list().map(\.configuration.image.reference))
        return try await imageCandidates { image, _ in !inUse.contains(image.reference) }
    }

    private func imageCandidates(
        where include: (ClientImage, ContainerSystemConfig) -> Bool
    ) async throws -> [PruneCandidate] {
        let config = try await systemConfig()
        var candidates: [PruneCandidate] = []
        for image in try await userImages(config) where include(image, config) {
            let summary = try await image.toImageResource(containerSystemConfig: config).toImageSummary()
            candidates.append(PruneCandidate(
                id: summary.reference, category: .images, name: summary.displayName,
                detail: summary.digestShort, sizeBytes: summary.sizeBytes
            ))
        }
        return candidates
    }

    /// Unpacked copies of image platforms this Mac doesn't run (`ImagePlatforms.preferred`)
    /// and no container uses, measured on disk, for every image the prune keeps
    /// (`deletedImages` go whole). The downloaded layers stay: the image's index still
    /// names them, so the blob cleanup keeps them.
    private func platformCandidates(keeping deletedImages: [PruneCandidate]) async throws -> [PruneCandidate] {
        let config = try await systemConfig()
        let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
        let snapshots = health.appRoot.appending(path: "snapshots", directoryHint: .isDirectory)
        let preferred = try ImagePlatforms.preferred()
        let deleting = Set(deletedImages.map(\.id))
        var running: [String: [Platform]] = [:]
        for container in try await client.list() {
            running[container.configuration.image.reference, default: []].append(container.configuration.platform)
        }
        var candidates: [PruneCandidate] = []
        for image in try await userImages(config) where !deleting.contains(image.reference) {
            guard let index = try? await image.index() else { continue }
            var platforms: [String] = []
            var bytes: Int64 = 0
            for manifest in index.manifests {
                guard let platform = manifest.platform, platform.architecture != "unknown", platform != preferred,
                      !(running[image.reference] ?? []).contains(platform),
                      let hex = manifest.digest.split(separator: ":").last
                else { continue }
                let folder = snapshots.appending(path: String(hex), directoryHint: .isDirectory)
                guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { continue }
                platforms.append(platform.description)
                bytes += Int64(clamping: FileManager.default.allocatedSize(of: folder))
            }
            guard !platforms.isEmpty else { continue }
            let summary = try await image.toImageResource(containerSystemConfig: config).toImageSummary()
            candidates.append(PruneCandidate(
                id: summary.reference, category: .platforms, name: summary.displayName,
                detail: platforms.joined(separator: ", "), sizeBytes: bytes, platforms: platforms
            ))
        }
        return candidates
    }

    /// Allocated bytes of each container's folder (sparse disk images count only
    /// what they hold), measured concurrently.
    /// A folder that doesn't exist is left out.
    private static func allocatedSizes(of ids: [String], in root: URL) async -> [String: Int64] {
        await withTaskGroup(of: (String, Int64?).self) { group in
            for id in ids {
                group.addTask {
                    let folder = root.appending(path: id, directoryHint: .isDirectory)
                    guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else {
                        return (id, nil)
                    }
                    return (id, Int64(clamping: FileManager.default.allocatedSize(of: folder)))
                }
            }
            var sizes: [String: Int64] = [:]
            for await (id, size) in group {
                if let size { sizes[id] = size }
            }
            return sizes
        }
    }

    func startSystem() async throws {
        try await systemCLI.startSystem()
    }

    // MARK: - Disk usage and DNS

    func diskUsage() async throws -> DiskUsageSummary {
        try await request {
            async let stats = ClientDiskUsage.get()
            async let health = ClientHealthCheck.ping(timeout: .seconds(5))
            return try await stats.toDiskUsageSummary(dataFolder: try? await health.appRoot)
        }
    }

    func listDNSDomains() async throws -> [String] {
        LocalDNSDomains.list()
    }

    func createDNSDomain(_ domain: String) async throws {
        guard LocalDNSDomains.isValid(domain) else {
            throw ContainerRuntimeError.requestFailed(message: "“\(domain)” isn't a valid domain name.")
        }
        try await systemCLI.runAsAdministrator(["system", "dns", "create", domain])
    }

    func deleteDNSDomain(_ domain: String) async throws {
        guard LocalDNSDomains.isValid(domain) else {
            throw ContainerRuntimeError.requestFailed(message: "“\(domain)” isn't a valid domain name.")
        }
        try await systemCLI.runAsAdministrator(["system", "dns", "delete", domain])
    }

    func stopSystem() async throws {
        try await systemCLI.stopSystem()
    }

    /// Pings the apiserver.  A stopped system reads as `.stopped` rather than an
    /// error; a missing installation still throws `.cliNotFound`.
    func systemStatus() async throws -> ContainerSystemStatus {
        do {
            return try await request {
                _ = try await ClientHealthCheck.ping(timeout: .seconds(5))
                return .running
            }
        } catch ContainerRuntimeError.systemNotRunning {
            return .stopped
        } catch ContainerRuntimeError.requestFailed(let message) {
            return .unknown(message)
        }
    }

    /// Like `container system version`, plus the parts the running system uses: the
    /// init image (`vminit`, tagged with its containerization version), the builder
    /// image and the default kernel.
    func componentVersions() async -> ContainerComponentVersions {
        async let cli = systemCLI.cliVersion()
        var versions = ContainerComponentVersions()
        if let health = try? await ClientHealthCheck.ping(timeout: .seconds(5)) {
            versions.services = health.apiServerVersion
            if let config = try? await systemConfig() {
                versions.containerization = VersionParsing.tag(ofImageReference: config.vminit.image)
                versions.builder = VersionParsing.tag(ofImageReference: config.build.image)
            }
            if let kernel = try? await ClientKernel.getDefaultKernel(for: .current) {
                // The default kernel is a symlink to the versioned file.
                let file = kernel.path.resolvingSymlinksInPath().lastPathComponent
                versions.kernel = VersionParsing.kernelVersion(fromFileName: file)
            }
        }
        versions.cli = await cli
        return versions
    }

    func systemSettings() async throws -> ContainerSystemSettings {
        try await request {
            let files = try await settingsFiles()
            let userData = FileManager.default.contents(atPath: files.user.string)
            let loadedData = FileManager.default.contents(atPath: files.loaded.string)
            // The user's file over the install's defaults: what the next start loads.
            let config = try await ConfigurationLoader.load(configurationFiles: [files.user, files.install])
            return config.toSystemSettings(
                configFileURL: URL(filePath: files.user.string),
                configFileExists: userData != nil,
                hasUnappliedChanges: userData != loadedData
            )
        }
    }

    func updateSystemSettings(_ edits: [SystemSettingEdit]) async throws {
        try await request {
            let files = try await settingsFiles()
            let userURL = URL(filePath: files.user.string)
            let original = (try? String(contentsOf: userURL, encoding: .utf8)) ?? ""
            let updated = edits.reduce(original) { document, edit in
                TOMLPatcher.set(edit.tomlValue, forKey: edit.key, inSection: edit.section, in: document)
            }

            // Check the edited file loads, with the new values, before replacing the user's.
            let scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let scratchFile = scratch.appending(path: "config.toml")
            try updated.write(to: scratchFile, atomically: true, encoding: .utf8)
            let check: ContainerSystemSettings
            do {
                check = try await ConfigurationLoader.load(
                    configurationFiles: [FilePath(scratchFile.path(percentEncoded: false)), files.install]
                ).toSystemSettings(configFileURL: userURL, configFileExists: true, hasUnappliedChanges: true)
            } catch {
                throw ContainerRuntimeError.requestFailed(
                    message: "config.toml couldn't be updated automatically (\(error.localizedDescription)). Edit it by hand."
                )
            }
            guard edits.allSatisfy({ $0.isApplied(in: check) }) else {
                throw ContainerRuntimeError.requestFailed(
                    message: "config.toml sets these values in a way the app can't change. Edit it by hand."
                )
            }

            try FileManager.default.createDirectory(
                at: userURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try updated.write(to: userURL, atomically: true, encoding: .utf8)
        }
    }

    /// The user's `config.toml`, the copy the running system loaded at start, and the
    /// install's own defaults.
    private func settingsFiles() async throws -> (user: FilePath, loaded: FilePath, install: FilePath) {
        let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
        return (
            user: ConfigurationLoader.configurationFile(.home),
            loaded: ConfigurationLoader.configurationFile(
                in: FilePath(health.appRoot.path(percentEncoded: false)), of: .appRoot
            ),
            install: ConfigurationLoader.configurationFile(
                in: FilePath(health.installRoot.path(percentEncoded: false)), of: .installRoot
            )
        )
    }

    // MARK: - Image management

    /// Images as `container image list` shows them. Mapping one image reads its index
    /// and every stored manifest and configuration from the image service, a few
    /// round trips each, so rows already mapped are reused (`ImageSummaryCache`) and
    /// a refresh usually costs the one listing.
    func listImages() async throws -> [ImageSummary] {
        try await request {
            let config = try await systemConfig()
            let images = try await userImages(config)
            var summaries: [ImageSummary] = []
            for image in images {
                if let known = imageSummaries.summary(reference: image.reference, digest: image.digest) {
                    summaries.append(known)
                    continue
                }
                let summary = try await image.toImageResource(containerSystemConfig: config).toImageSummary()
                imageSummaries.store(summary, reference: image.reference, digest: image.digest)
                summaries.append(summary)
            }
            imageSummaries.keep(only: Set(images.map(\.reference)))
            return summaries
        }
    }

    /// The image rendered as `container image inspect <reference>` prints it.
    func inspectImage(reference: String) async throws -> ImageInspection {
        try await request(id: reference) {
            let config = try await systemConfig()
            let resource = try await image(reference: reference, config: config)
                .toImageResource(containerSystemConfig: config)
            return ImageInspection(json: try renderInspectJSON([resource]), details: resource.toImageDetails())
        }
    }

    /// Removes the image and garbage-collects blobs nothing references any more,
    /// like `container image delete <reference>`.  The runtime's own images are
    /// refused.
    func deleteImage(reference: String) async throws {
        try await request(id: reference) {
            let config = try await systemConfig()
            let image = try await image(reference: reference, config: config)
            guard !isInfrastructureImage(image.reference, infrastructureReferences: infrastructureReferences(config)) else {
                throw ContainerRuntimeError.requestFailed(
                    message: "\(reference) is used by the container system and can't be deleted"
                )
            }
            try await ClientImage.delete(reference: image.reference, garbageCollect: false)
            _ = try await ClientImage.cleanUpOrphanedBlobs()
        }
    }

    /// Removes dangling (untagged) images and unreferenced blobs, like
    /// `container image prune`, and returns the bytes reclaimed.
    func pruneImages() async throws -> Int64 {
        try await request {
            let config = try await systemConfig()
            for image in try await userImages(config) where !Self.hasTag(image.reference) {
                try? await ClientImage.delete(reference: image.reference, garbageCollect: false)
            }
            let (_, reclaimed) = try await ClientImage.cleanUpOrphanedBlobs()
            return Int64(clamping: reclaimed)
        }
    }

    /// Fetches and unpacks the image like `container image pull`, but only for the
    /// default platform (`ImagePlatforms`), not every platform the image offers.
    func pullImage(reference: String, progress: @escaping ImageProgressHandler) async throws -> String {
        // Another platform of an image already here keeps its digest: map it again.
        defer { imageSummaries.removeAll() }
        return try await request(id: reference) {
            let config = try await systemConfig()
            let normalized = try ClientImage.normalizeReference(reference, containerSystemConfig: config)
            let platform = try await Self.pullPlatform(for: normalized, config: config)
            let tracker = ProgressTracker(progress)
            await tracker.send([.description("Fetching image")])
            let image = try await ClientImage.pull(
                reference: normalized, platform: platform, containerSystemConfig: config,
                progressUpdate: tracker.handler
            )
            await tracker.send([.description("Unpacking image")])
            try await image.unpack(platform: platform, progressUpdate: tracker.handler)
            return image.reference
        }
    }

    /// The platform to pull: the default one, unless the registry says the image
    /// doesn't have it (`ImagePlatforms.pull`). `CONTAINER_DEFAULT_PLATFORM` always wins.
    static func pullPlatform(for reference: String, config: ContainerSystemConfig) async throws -> Platform? {
        if let fromEnvironment = try DefaultPlatform.fromEnvironment() { return fromEnvironment }
        let preferred = try ImagePlatforms.preferred()
        let available = try? await ClientImage.platforms(reference: reference, containerSystemConfig: config)
        return ImagePlatforms.pull(available: available, preferred: preferred)
    }

    /// One platform for every image saved together: all of them when each image has
    /// all its platforms stored, else the default one.
    static func savePlatform(for references: [String], config: ContainerSystemConfig) async throws -> Platform? {
        if let fromEnvironment = try DefaultPlatform.fromEnvironment() { return fromEnvironment }
        var platforms: [Platform?] = []
        for reference in references {
            let image = try await ClientImage.get(reference: reference, containerSystemConfig: config)
            platforms.append(try await image.transferPlatform())
        }
        if platforms.allSatisfy({ $0 == nil }) { return nil }
        if platforms.count == 1 { return platforms[0] }
        return try ImagePlatforms.preferred()
    }

    func removeImagePlatforms(reference: String, platforms: [String]) async throws {
        try await request(id: reference) {
            let config = try await systemConfig()
            let image = try await ClientImage.get(reference: reference, containerSystemConfig: config)
            for platform in platforms {
                try await image.deleteSnapshot(platform: try Platform(from: platform))
            }
        }
    }

    /// Gives the image another name, like `container image tag`.
    func tagImage(reference: String, as newReference: String) async throws -> String {
        try await request(id: reference) {
            let config = try await systemConfig()
            let existing = try await ClientImage.get(reference: reference, containerSystemConfig: config)
            let target = try ClientImage.normalizeReference(newReference, containerSystemConfig: config)
            return try await existing.tag(new: target).reference
        }
    }

    /// Uploads the image to its registry, like `container image push`.
    func pushImage(reference: String, progress: @escaping ImageProgressHandler) async throws {
        try await request(id: reference) {
            let config = try await systemConfig()
            let image = try await ClientImage.get(reference: reference, containerSystemConfig: config)
            let platform = try await image.transferPlatform()
            let tracker = ProgressTracker(progress)
            await tracker.send([.description("Pushing image")])
            try await image.push(
                platform: platform, scheme: .https, containerSystemConfig: config,
                progressUpdate: tracker.handler
            )
        }
    }

    /// Writes the images to an OCI tar archive, like `container image save -o`.
    func saveImages(references: [String], to url: URL) async throws {
        try await request(id: references.first) {
            let config = try await systemConfig()
            let platform = try await Self.savePlatform(for: references, config: config)
            // The apiserver writes the file itself: start from an empty one, as the CLI
            // does for its temporary file.
            let path = url.path(percentEncoded: false)
            guard FileManager.default.createFile(atPath: path, contents: nil) else {
                throw ContainerRuntimeError.requestFailed(message: "Couldn't create \(url.lastPathComponent)")
            }
            do {
                try await ClientImage.save(references: references, out: path, platform: platform, containerSystemConfig: config)
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    /// Imports a tar archive and unpacks what it holds, like `container image load -i`.
    func loadImages(from url: URL, progress: @escaping ImageProgressHandler) async throws -> [String] {
        defer { imageSummaries.removeAll() }
        return try await request {
            let tracker = ProgressTracker(progress)
            await tracker.send([.description("Loading archive")])
            let result = try await ClientImage.load(from: url.path(percentEncoded: false))
            await tracker.send([.description("Unpacking image")])
            for image in result.images {
                try await image.unpack(platform: nil, progressUpdate: tracker.handler)
            }
            return result.images.map(\.reference)
        }
    }

    // MARK: - Builder

    func builderStatus() async throws -> BuilderStatus? {
        try await request {
            guard let snapshot = try await client.list(
                filters: ContainerListFilters(ids: [BuilderStatus.containerID])
            ).first else { return nil }
            let config = try await systemConfig()
            let resources = snapshot.configuration.resources
            let wanted = try? Parser.resources(
                cpus: nil, memory: nil,
                defaultCPUs: config.build.cpus, defaultMemory: config.build.memory
            )
            let isOutdated = snapshot.configuration.image.reference != config.build.image
                || (wanted.map { $0.cpus != resources.cpus || $0.memoryInBytes != resources.memoryInBytes } ?? false)
            return BuilderStatus(
                state: BuilderStatus.State(rawValue: snapshot.status.rawValue) ?? .unknown,
                image: snapshot.configuration.image.reference,
                cpus: resources.cpus,
                memoryBytes: resources.memoryInBytes,
                address: snapshot.status == .running
                    ? snapshot.networks.first.map { $0.ipv4Address.address.description }
                    : nil,
                startedAt: snapshot.startedDate,
                isOutdated: isOutdated
            )
        }
    }

    func startBuilder(progress: @escaping ImageProgressHandler) async throws {
        try await request {
            let config = try await systemConfig()
            let tracker = ProgressTracker(progress)
            await tracker.send([.description("Starting builder")])
            try await Builder.start(
                cpus: nil, memory: nil,
                log: Logger(label: "com.opensoutheners.ContainerApp.builder"),
                progressUpdate: tracker.handler,
                containerSystemConfig: config
            )
        }
    }

    func stopBuilder() async throws {
        try await request {
            guard try await client.list(filters: ContainerListFilters(ids: [BuilderStatus.containerID])).first != nil
            else { return }
            try await client.stop(id: BuilderStatus.containerID)
        }
    }

    func deleteBuilder() async throws {
        try await request {
            guard let snapshot = try await client.list(
                filters: ContainerListFilters(ids: [BuilderStatus.containerID])
            ).first else { return }
            if snapshot.status != .stopped {
                try await client.stop(id: snapshot.id)
            }
            try await client.delete(id: snapshot.id)
        }
    }

    // MARK: - Image builds

    /// The vsock port the builder shim listens on (`container build --vsock-port`).
    private static let builderPort: UInt32 = 8088
    /// The CLI rejects larger Dockerfiles before building (apple/container#735).
    static let maxDockerfileBytes = 16 * 1024

    /// Builds like `container build -f <dockerfile> -t <tag> <context>` with the default
    /// OCI output: starts BuildKit (`Builder.start`, with the system's `[container.dns]`
    /// and `[build]` defaults), dials it, builds, then loads the archive it exports into
    /// the image store, unpacks it and tags it. BuildKit's progress is written for a
    /// terminal, so it goes through a pipe the build treats as one (see
    /// `BuildOutputScreen`).
    func buildImage(_ build: ImageBuildRequest, events: @escaping ImageBuildEventHandler) async throws -> String {
        try await request {
            let config = try await systemConfig()
            let log = Logger(label: "com.opensoutheners.ContainerApp.build")

            let dockerfile = try Data(contentsOf: build.dockerfile)
            guard dockerfile.count < Self.maxDockerfileBytes else {
                throw ContainerRuntimeError.requestFailed(
                    message: "The Dockerfile is \(dockerfile.count) bytes; the builder takes at most 16 KB (apple/container#735)")
            }
            let dockerignore = try? Data(contentsOf: URL(filePath: build.dockerfile.path(percentEncoded: false) + ".dockerignore"))
            let platforms: [ContainerizationOCI.Platform] = try {
                if !build.platforms.isEmpty { return try build.platforms.map { try ContainerizationOCI.Platform(from: $0) } }
                if let fromEnvironment = try DefaultPlatform.fromEnvironment(log: log) { return [fromEnvironment] }
                return [try ContainerizationOCI.Platform(from: "linux/arm64")]
            }()
            let tag = try ClientImage.normalizeReference(build.tag, containerSystemConfig: config)
            let otherTags = try build.additionalTags.map {
                try ClientImage.normalizeReference($0, containerSystemConfig: config)
            }
            // Read now, as the CLI does, so a missing file fails before the builder starts.
            let secrets: [String: Data] = try build.secrets.mapValues { try Data(contentsOf: $0) }

            let startProgress: ProgressUpdateHandler = { updates in
                for case .setDescription(let text) in updates { events(.step(text)) }
            }
            events(.step("Starting builder"))
            let (builder, threads) = try await connectBuilder(
                config: config, ssh: build.forwardSSHAgent, log: log, progress: startProgress)
            // The builder shuts its event loops down after a build that completes; this
            // covers one that fails (a second shutdown just throws).
            defer { Task.detached { try? await threads.shutdownGracefully() } }

            let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
            let buildID = UUID().uuidString
            let exportFolder = health.appRoot
                .appendingPathComponent(Builder.builderResourceDir)
                .appendingPathComponent(buildID)
            try FileManager.default.createDirectory(at: exportFolder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: exportFolder) }
            let archive = exportFolder.appendingPathComponent("out.tar")

            // The builder writes its output to `terminal.handle`; read it from the pipe as
            // it comes. A pipe has no window size, so the builder keeps its default width.
            let pipe = Pipe()
            let reader = pipe.fileHandleForReading
            reader.readabilityHandler = { handle in
                let data = handle.availableData
                if !data.isEmpty { events(.output(data)) }
            }
            defer {
                reader.readabilityHandler = nil
                try? pipe.fileHandleForWriting.close()
                // Whatever was written after the last callback.
                if let rest = try? reader.readToEnd(), !rest.isEmpty { events(.output(rest)) }
                try? reader.close()
            }
            let terminal = try Terminal(descriptor: pipe.fileHandleForWriting.fileDescriptor, setInitState: false)

            events(.step("Building"))
            try await builder.build(Builder.BuildConfig(
                buildID: buildID,
                contentStore: RemoteContentStoreClient(),
                buildArgs: build.buildArgs,
                secrets: secrets,
                ssh: build.forwardSSHAgent ? "default" : "",
                contextDir: build.contextDirectory.path(percentEncoded: false),
                dockerfile: dockerfile,
                dockerignore: dockerignore,
                labels: build.labels,
                noCache: build.noCache,
                platforms: platforms,
                terminal: terminal,
                tags: [tag] + otherTags,
                target: build.target,
                quiet: false,
                exports: [Builder.BuildExport(type: "oci", destination: archive, additionalFields: [:], rawValue: "type=oci")],
                cacheIn: [],
                cacheOut: [],
                pull: build.pull,
                containerSystemConfig: config
            ))

            events(.step("Unpacking built image"))
            let result = try await ClientImage.load(from: archive.path(percentEncoded: false), force: false)
            guard result.rejectedMembers.isEmpty else {
                throw ContainerRuntimeError.requestFailed(message: "The built image archive holds invalid entries")
            }
            for image in result.images {
                try Task.checkCancellation()
                try await image.unpack(platform: nil, progressUpdate: { _ in })
                for name in [tag] + otherTags { _ = try await image.tag(new: name) }
            }
            return tag
        }
    }

    /// Starts the builder container when needed and connects to its shim, retrying (and
    /// restarting it) for up to five minutes while BuildKit comes up, as the CLI does.
    private func connectBuilder(
        config: ContainerSystemConfig, ssh: Bool, log: Logger, progress: @escaping ProgressUpdateHandler
    ) async throws -> (Builder, MultiThreadedEventLoopGroup) {
        let start: @Sendable () async throws -> Void = {
            try await Builder.start(
                cpus: nil, memory: nil, log: log, ssh: ssh, progressUpdate: progress, containerSystemConfig: config
            )
        }
        try await start()
        return try await withThrowingTaskGroup(of: (Builder, MultiThreadedEventLoopGroup).self) { group in
            defer { group.cancelAll() }
            group.addTask {
                while true {
                    try Task.checkCancellation()
                    let threads = MultiThreadedEventLoopGroup(numberOfThreads: 2)
                    do {
                        let socket = try await ContainerClient().dial(id: Builder.builderContainerId, port: Self.builderPort)
                        let builder = try await Builder(socket: socket, group: threads, logger: log)
                        // Answers once BuildKit is running.
                        _ = try await builder.info()
                        return (builder, threads)
                    } catch is CancellationError {
                        try? await threads.shutdownGracefully()
                        throw CancellationError()
                    } catch {
                        try? await threads.shutdownGracefully()
                        try await start()
                        // Gives the shim time to listen on vsock.
                        try await Task.sleep(for: .seconds(5))
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(300))
                throw ContainerRuntimeError.requestFailed(message: "Timed out waiting for the builder to start")
            }
            guard let connected = try await group.next() else {
                throw ContainerRuntimeError.requestFailed(message: "The builder isn't running")
            }
            return connected
        }
    }

    // MARK: - Volume management

    func listVolumes() async throws -> [VolumeSummary] {
        try await request { try await volumeSummaries() }
    }

    /// Every volume with its disk use and the containers that mount it.  Mounts are
    /// read from every container, including the hidden machine and cluster ones, so
    /// a volume they use never reads as unused.
    private func volumeSummaries() async throws -> [VolumeSummary] {
        async let volumes = ClientVolume.list()
        async let containers = client.list()
        var usedBy: [String: [String]] = [:]
        for container in try await containers {
            for mount in container.configuration.mounts where mount.isVolume {
                if let name = mount.volumeName { usedBy[name, default: []].append(container.id) }
            }
        }
        let configurations = try await volumes
        let sizes = await withTaskGroup(of: (String, Int64?).self) { group in
            for volume in configurations {
                group.addTask {
                    // Older apiservers may not know the route: leave the size unmeasured.
                    (volume.name, (try? await ClientVolume.volumeDiskUsage(name: volume.name)).map { Int64(clamping: $0) })
                }
            }
            var sizes: [String: Int64] = [:]
            for await (name, size) in group {
                if let size { sizes[name] = size }
            }
            return sizes
        }
        return configurations.map {
            $0.toVolumeSummary(sizeBytes: sizes[$0.name], usedBy: usedBy[$0.name] ?? [])
        }
    }

    func createVolume(name: String) async throws {
        try await request {
            guard VolumeStorage.isValidVolumeName(name) else {
                throw ContainerRuntimeError.requestFailed(
                    message: "\"\(name)\" isn't a valid volume name: use letters, digits, '.', '_' and '-', starting with a letter or digit."
                )
            }
            _ = try await ClientVolume.create(name: name)
        }
    }

    func deleteVolume(name: String) async throws {
        try await request(id: name) {
            try await ClientVolume.delete(name: name)
        }
    }

    // MARK: - Network management

    func listNetworks() async throws -> [NetworkSummary] {
        try await request { try await networkSummaries() }
    }

    /// Every network with the containers attached to it.  Like `container network
    /// prune`, a container counts whether it runs or not, and the hidden machine and
    /// cluster containers count too.
    private func networkSummaries() async throws -> [NetworkSummary] {
        async let networks = NetworkClient().list()
        async let containers = client.list()
        var members: [String: [NetworkSummary.Member]] = [:]
        for container in try await containers {
            let addresses = Dictionary(
                container.networks.map { ($0.network, $0.ipv4Address.description) },
                uniquingKeysWith: { first, _ in first }
            )
            for attachment in container.configuration.networks {
                let address = addresses[attachment.network].map { String($0.split(separator: "/").first ?? "") }
                members[attachment.network, default: []].append(
                    NetworkSummary.Member(containerID: container.id, ipv4Address: address)
                )
            }
        }
        return try await networks.map { $0.toNetworkSummary(members: members[$0.name] ?? []) }
    }

    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async throws {
        try await request {
            guard NetworkResource.nameValid(name) else {
                throw ContainerRuntimeError.requestFailed(
                    message: "\"\(name)\" isn't a valid network name: use lowercase letters, digits, '.', '_' and '-', up to 63 characters, starting and ending with a letter or digit."
                )
            }
            let subnet: CIDRv4?
            do {
                subnet = try ipv4Subnet.map { try CIDRv4($0) }
            } catch {
                throw ContainerRuntimeError.requestFailed(
                    message: "\"\(ipv4Subnet ?? "")\" isn't a valid IPv4 subnet, e.g. 192.168.100.0/24."
                )
            }
            let configuration = try NetworkConfiguration(
                name: name,
                mode: mode == .hostOnly ? .hostOnly : .nat,
                ipv4Subnet: subnet,
                plugin: "container-network-vmnet"
            )
            _ = try await NetworkClient().create(configuration: configuration)
        }
    }

    /// Refuses the built-in network, like `container network delete`.
    func deleteNetwork(name: String) async throws {
        try await request(id: name) {
            let networkClient = NetworkClient()
            if try await networkClient.get(id: name).isBuiltin {
                throw ContainerRuntimeError.requestFailed(message: "\(name) is the built-in network and can't be deleted")
            }
            try await networkClient.delete(id: name)
        }
    }
}

// MARK: - Image transfer progress

/// Turns the library's progress events into `ImageTransferProgress` for the UI.
actor ProgressTracker {
    private var progress = ImageTransferProgress()
    private let report: ImageProgressHandler

    init(_ report: @escaping ImageProgressHandler) {
        self.report = report
    }

    nonisolated var handler: ProgressUpdateHandler {
        { [self] events in await self.receive(events) }
    }

    func send(_ events: [ImageTransferProgress.Event]) {
        progress.apply(events)
        report(progress)
    }

    private func receive(_ events: [ProgressUpdateEvent]) {
        send(events.compactMap { event -> ImageTransferProgress.Event? in
            switch event {
            case .setDescription(let text): .description(text)
            case .addSize(let value): .addSize(value)
            case .setSize(let value): .setSize(value)
            case .addTotalSize(let value): .addTotalSize(value)
            case .setTotalSize(let value): .setTotalSize(value)
            case .addItems(let value): .addItems(value)
            case .setItems(let value): .setItems(value)
            case .addTotalItems(let value): .addTotalItems(value)
            case .setTotalItems(let value): .setTotalItems(value)
            default: nil
            }
        })
    }
}
