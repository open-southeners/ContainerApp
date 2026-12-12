import Foundation

/// One reading of the container list with the stats of its running containers.
struct ContainerListWithStats: Sendable {
    var containers: [ContainerSummary]
    var stats: [ContainerStats]
}

/// Abstraction over a container backend (CLI or native Swift).
/// All methods are async throws so the caller never blocks the main actor.
protocol ContainerRuntime: Sendable {
    func listContainers() async throws -> [ContainerSummary]
    /// `container inspect <id>`: its JSON plus the same data as display values.
    func inspect(id: String) async throws -> ContainerInspection
    /// Reads the container's `source` log after `offset`, or its last `tail` lines when
    /// `offset` is nil, like `container logs [-n] [--boot]`; call again with the
    /// returned offset to follow it (`-f`).
    func readLog(id: String, source: LogSource, after offset: UInt64?, tail: Int) async throws -> LogChunk
    func stats(id: String?) async throws -> [ContainerStats]
    /// The container list and the stats of its running containers, read together:
    /// what the live poll needs every tick. Defaults to the two calls side by side.
    func listContainersWithStats() async throws -> ContainerListWithStats
    /// Starts a stopped/created/exited container (`container start <id>`).
    func start(id: String) async throws
    func stop(id: String) async throws
    func kill(id: String) async throws
    func delete(id: String) async throws
    /// Creates a container from `request` and starts it detached, like `container run
    /// -d`: fetches and unpacks the image (and the init image) first, reporting that in
    /// `progress`. Returns the new container's id.
    func runContainer(_ request: ContainerRunRequest, progress: @escaping ImageProgressHandler) async throws -> String
    /// What a prune of `kind` would delete, with the disk space each item holds.
    /// Stopped containers and volumes are deleted one by one from this list
    /// (`delete(id:)`, `deleteVolume(name:)`), so the user confirms exactly what goes;
    /// dangling images go through `pruneImages()`, other platforms through
    /// `removeImagePlatforms(reference:platforms:)`.
    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview
    func startSystem() async throws
    func stopSystem() async throws
    func systemStatus() async throws -> ContainerSystemStatus
    /// The container system's settings: the user's `config.toml` merged with the
    /// defaults, i.e. what the system uses after its next start.
    func systemSettings() async throws -> ContainerSystemSettings
    /// Writes `edits` to the user's `config.toml`, keeping the rest of the file. They
    /// apply when the container system next starts.
    func updateSystemSettings(_ edits: [SystemSettingEdit]) async throws
    /// Versions of the installed container system's parts. Never throws: a part
    /// that can't be read (system stopped, not installed) is left nil.
    func componentVersions() async -> ContainerComponentVersions

    // MARK: - Image management

    // MARK: - Builder

    /// The BuildKit builder container, like `container builder status`; nil when there
    /// isn't one (it's created by the first build or `startBuilder`).
    func builderStatus() async throws -> BuilderStatus?
    /// Starts the builder like `container builder start`, with the running system's
    /// `[build]` settings, recreating it first when they've changed.
    func startBuilder(progress: @escaping ImageProgressHandler) async throws
    /// Stops the builder like `container builder stop`; nothing to do when there's none.
    func stopBuilder() async throws
    /// Stops the builder if it runs, then deletes it, like `container builder delete
    /// --force`; nothing to do when there's none. The next build creates it again.
    func deleteBuilder() async throws

    /// `container image list --format json` decoded into `ImageSummary` values.
    func listImages() async throws -> [ImageSummary]
    /// `container image inspect <reference>`: its JSON plus the same data as display values.
    /// Throws `.notFound(id:)` when the reference is unknown to the runtime.
    func inspectImage(reference: String) async throws -> ImageInspection
    /// `container image delete <reference>` — removes the image from the local store.
    func deleteImage(reference: String) async throws
    /// `container image prune` — removes dangling images and returns the bytes reclaimed.
    func pruneImages() async throws -> Int64
    /// Deletes the unpacked copies of the image's `platforms` (e.g. `linux/amd64`),
    /// keeping the image; a platform is unpacked again when something runs it.
    func removeImagePlatforms(reference: String, platforms: [String]) async throws
    /// `container image pull <reference>`: fetches the image and unpacks it, reporting
    /// progress. Returns the full reference it was stored under.
    func pullImage(reference: String, progress: @escaping ImageProgressHandler) async throws -> String
    /// `container image tag <reference> <newReference>`. Returns the full new reference.
    func tagImage(reference: String, as newReference: String) async throws -> String
    /// `container image push <reference>`, with the registry login the user set up
    /// with `container registry login`.
    func pushImage(reference: String, progress: @escaping ImageProgressHandler) async throws
    /// `container image save -o <url> <references…>`: writes an OCI tar archive.
    func saveImages(references: [String], to url: URL) async throws
    /// `container image load -i <url>`: imports every image in a tar archive and
    /// unpacks it. Returns the references loaded.
    func loadImages(from url: URL, progress: @escaping ImageProgressHandler) async throws -> [String]
    /// `container build`: starts the BuildKit builder container if it isn't running,
    /// builds `request` in it, then loads, unpacks and tags the result. Reports steps
    /// and BuildKit's output through `events`. Returns the full reference of the image.
    func buildImage(_ request: ImageBuildRequest, events: @escaping ImageBuildEventHandler) async throws -> String

    // MARK: - Volume management

    /// `container volume list`, with each volume's disk use and the containers mounting it.
    func listVolumes() async throws -> [VolumeSummary]
    /// `container volume create <name>`.
    func createVolume(name: String) async throws
    /// `container volume delete <name>`; fails while a container mounts it.
    func deleteVolume(name: String) async throws

    // MARK: - Disk usage and DNS

    /// `container system df`: space used and reclaimable per kind of resource.
    func diskUsage() async throws -> DiskUsageSummary
    /// `container system dns list`: the local DNS domains set up on this Mac.
    func listDNSDomains() async throws -> [String]
    /// `container system dns create <domain>`, run as an administrator (macOS asks
    /// for the password). Throws `CancellationError` when the user cancels.
    func createDNSDomain(_ domain: String) async throws
    /// `container system dns delete <domain>`, run as an administrator.
    func deleteDNSDomain(_ domain: String) async throws

    // MARK: - Network management

    /// `container network list`, with the containers attached to each network.
    func listNetworks() async throws -> [NetworkSummary]
    /// `container network create [--internal] [--subnet <cidr>] <name>`.
    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async throws
    /// `container network delete <name>`; fails for the built-in network or one in use.
    func deleteNetwork(name: String) async throws

    // MARK: Registries

    /// `container registry list`: the registries this Mac is signed in to, from the
    /// Keychain. Works while the container system is stopped.
    func listRegistryLogins() async throws -> [RegistryLogin]
    /// `container registry login --username <user> --password-stdin <host>`: checks the
    /// credentials with the registry over HTTPS, then saves them to the Keychain, where
    /// the container system reads them for pulls and pushes. `host` is already
    /// normalized (`RegistryHost.normalized`).
    func signInToRegistry(host: String, username: String, password: String) async throws
    /// `container registry logout <host>`: deletes the saved login.
    func signOutOfRegistry(host: String) async throws

    // MARK: Image updates

    /// Asks the image's registry whether its tag now names a different image. With
    /// `allowKeychainPrompt` false, a registry login macOS would ask about first is
    /// left out rather than prompting. Registry failures come back as an
    /// `.unavailable` outcome; a missing local image throws.
    func checkImageUpdate(reference: String, allowKeychainPrompt: Bool) async throws -> ImageUpdateCheck
    /// Replaces the container with one made from its own settings and the newest
    /// image for its reference (pulled first when `pullFirst`), keeping its name and
    /// starting it again if it was running. `phase` reports each step, `progress` the pull.
    func recreateContainer(
        id: String, pullFirst: Bool,
        phase: @escaping @Sendable (ContainerRecreation.Phase) -> Void,
        progress: @escaping ImageProgressHandler
    ) async throws

    // MARK: System page

    /// The running system's services, folders, default kernel and properties.
    func systemInfo() async throws -> ContainerSystemInfo
    /// The container services' own log entries from the last `window`, like
    /// `container system logs --last`.
    func systemLogs(last window: SystemLogWindow) async throws -> [SystemLogEntry]
}

extension ContainerRuntime {
    func listContainersWithStats() async throws -> ContainerListWithStats {
        async let containers = listContainers()
        async let stats = stats(id: nil)
        return ContainerListWithStats(containers: try await containers, stats: try await stats)
    }
}
