/// Abstraction over a container backend (CLI or native Swift).
/// All methods are async throws so the caller never blocks the main actor.
protocol ContainerRuntime: Sendable {
    func listContainers() async throws -> [ContainerSummary]
    /// `container inspect <id>`: its JSON plus the same data as display values.
    func inspect(id: String) async throws -> ContainerInspection
    func logs(id: String, lines: Int) async throws -> String
    func stats(id: String?) async throws -> [ContainerStats]
    /// Starts a stopped/created/exited container (`container start <id>`).
    func start(id: String) async throws
    func stop(id: String) async throws
    func kill(id: String) async throws
    func delete(id: String) async throws
    /// What a prune of `kind` would delete, with the disk space each item holds.
    /// Stopped containers and volumes are deleted one by one from this list
    /// (`delete(id:)`, `deleteVolume(name:)`), so the user confirms exactly what goes;
    /// dangling images go through `pruneImages()`.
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

    /// `container image list --format json` decoded into `ImageSummary` values.
    func listImages() async throws -> [ImageSummary]
    /// `container image inspect <reference>`: its JSON plus the same data as display values.
    /// Throws `.notFound(id:)` when the reference is unknown to the runtime.
    func inspectImage(reference: String) async throws -> ImageInspection
    /// `container image delete <reference>` — removes the image from the local store.
    func deleteImage(reference: String) async throws
    /// `container image prune` — removes dangling images and returns the bytes reclaimed.
    func pruneImages() async throws -> Int64

    // MARK: - Volume management

    /// `container volume list`, with each volume's disk use and the containers mounting it.
    func listVolumes() async throws -> [VolumeSummary]
    /// `container volume create <name>`.
    func createVolume(name: String) async throws
    /// `container volume delete <name>`; fails while a container mounts it.
    func deleteVolume(name: String) async throws
}
