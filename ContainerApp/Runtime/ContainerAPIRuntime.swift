import ContainerAPIClient
import ContainerizationError
import ContainerizationOCI
import ContainerPersistence
import ContainerResource
import Foundation
import SystemPackage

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

    private let client = ContainerClient()
    private let systemCLI: ContainerSystemCLI

    // MARK: Init

    init(systemCLI: ContainerSystemCLI = ContainerSystemCLI()) {
        self.systemCLI = systemCLI
    }

    // MARK: - Error mapping

    /// Runs `body`, translating library errors into `ContainerRuntimeError`.
    /// Pass the `id` when the request targets a specific container or image so a
    /// "not found" can be reported as `.notFound(id:)`.
    private func request<T>(id: String? = nil, _ body: () async throws -> T) async throws -> T {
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
            return .requestFailed(message: message)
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
    private func systemConfig() async throws -> ContainerSystemConfig {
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

    /// The last `lines` lines of the container's stdio log, like `container logs -n`.
    func logs(id: String, lines: Int) async throws -> String {
        try await request(id: id) {
            // [0] is the container's stdio log, [1] the VM boot log.
            let handles = try await client.logs(id: id)
            defer { handles.forEach { try? $0.close() } }
            guard let handle = handles.first else { return "" }
            return try Self.tail(handle, lines: lines).joined(separator: "\n")
        }
    }

    /// Reads backwards from the end of `handle` in 1 KB chunks until `lines`
    /// non-empty lines are collected (the CLI's `logs -n` algorithm).
    nonisolated static func tail(_ handle: FileHandle, lines count: Int) throws -> [String] {
        var buffer = Data()
        var offset = try handle.seekToEnd()
        var lines: [String] = []
        while offset > 0, lines.count < count {
            let readSize = min(1024, offset)
            offset -= readSize
            try handle.seek(toOffset: offset)
            buffer.insert(contentsOf: handle.readData(ofLength: Int(readSize)), at: 0)
            if let chunk = String(data: buffer, encoding: .utf8) {
                lines = chunk.components(separatedBy: .newlines).filter { !$0.isEmpty }
            }
        }
        return Array(lines.suffix(count))
    }

    /// Stats for one container, or for every running container when `id` is nil.
    /// A container that stops between listing and sampling is left out rather than
    /// failing the whole sample.
    func stats(id: String?) async throws -> [ContainerApp.ContainerStats] {
        try await request(id: id) {
            if let id {
                return [try await client.stats(id: id).toContainerStats()]
            }
            let running = try await containerSnapshots(status: .running)
            return await withTaskGroup(of: ContainerApp.ContainerStats?.self) { group in
                for snapshot in running {
                    group.addTask { [client] in
                        try? await client.stats(id: snapshot.id).toContainerStats()
                    }
                }
                var collected: [ContainerApp.ContainerStats] = []
                for await stats in group {
                    if let stats { collected.append(stats) }
                }
                return collected
            }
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
            case .danglingImages:
                return PrunePreview(kind: kind, candidates: try await danglingImageCandidates())
            case .everything:
                let containers = try await stoppedContainerCandidates()
                let volumes = try await volumeCandidates(deleting: Set(containers.map(\.id)))
                let images = try await danglingImageCandidates()
                return PrunePreview(kind: kind, candidates: containers + volumes + images)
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

    private func danglingImageCandidates() async throws -> [PruneCandidate] {
        let config = try await systemConfig()
        var candidates: [PruneCandidate] = []
        for image in try await userImages(config) where !Self.hasTag(image.reference) {
            let summary = try await image.toImageResource(containerSystemConfig: config).toImageSummary()
            candidates.append(PruneCandidate(
                id: summary.reference, category: .images, name: summary.displayName,
                detail: summary.digestShort, sizeBytes: summary.sizeBytes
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

    func listImages() async throws -> [ImageSummary] {
        try await request {
            let config = try await systemConfig()
            var summaries: [ImageSummary] = []
            for image in try await userImages(config) {
                summaries.append(try await image.toImageResource(containerSystemConfig: config).toImageSummary())
            }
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
}
