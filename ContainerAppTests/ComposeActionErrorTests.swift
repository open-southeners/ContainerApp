import Testing
import Foundation
@testable import ContainerApp

// MARK: - Helpers

/// Builds a minimal `ComposeProject` for a given project name and service list.
private func makeProject(
    projectName: String,
    serviceNames: [String] = ["web"]
) -> ComposeProject {
    ComposeProject(
        id: "/tmp/\(projectName)/compose.yml",
        fileURL: URL(fileURLWithPath: "/tmp/\(projectName)/compose.yml"),
        projectName: projectName,
        displayName: projectName,
        serviceNames: serviceNames,
        serviceImages: [:]
    )
}

// MARK: - Test suite

/// Regression tests for the error-visibility ordering in compose actions.
///
/// The invariant: when a compose action fails, the `errorMessage` set by `handle(_:)`
/// must survive the subsequent quiet refresh.  Before the fix, `downProject` and
/// `downService` called `handle(error)` first and then `refresh(quiet: true)`, which
/// cleared `errorMessage` on the refresh's success path.
@MainActor
@Suite("ComposeAction error-visibility regression")
struct ComposeActionErrorTests {

    // MARK: upProject failure surfaces errorMessage

    @Test("upProject failure sets errorMessage and stores stderr in lastComposeOutput")
    func upProjectFailureSetsErrorMessage() async {
        let containerRuntime = MockContainerRuntime()
        let composeRuntime = MockComposeRuntime(
            containerRuntime: containerRuntime,
            failNextUp: .commandFailed(exitCode: 1, stderr: "mock failure")
        )
        let vm = ContainersViewModel(
            runtime: containerRuntime,
            composeRuntime: composeRuntime
        )

        let project = makeProject(projectName: "testapp")
        let task = vm.upProject(project)
        await task.value

        #expect(vm.errorMessage != nil, "errorMessage must be non-nil after a failed upProject")
        #expect(
            vm.lastComposeOutput == "mock failure",
            "lastComposeOutput should contain the stderr from the failed command"
        )
        #expect(
            !vm.busyComposeProjects.contains(project.id),
            "project must be removed from busyComposeProjects after the action completes"
        )
    }

    // MARK: downProject failure surfaces errorMessage

    @Test("downProject stop failure sets errorMessage and clears busy flag")
    func downProjectStopFailureSetsErrorMessage() async {
        let containerRuntime = FailingStopMockRuntime()
        let composeRuntime = MockComposeRuntime()
        let vm = ContainersViewModel(
            runtime: containerRuntime,
            composeRuntime: composeRuntime
        )

        // Seed one running container so downProject has something to stop.
        let project = makeProject(projectName: "myproj", serviceNames: ["svc"])
        vm.containers = [
            ContainerSummary(
                id: "myproj-svc",
                name: "myproj-svc",
                image: "nginx:latest",
                state: .running,
                status: "Up",
                command: nil,
                createdAt: nil,
                startedAt: nil,
                ports: nil,
                cpuText: nil,
                memoryText: nil,
                imageReference: nil
            ),
        ]

        let task = vm.downProject(project)
        await task.value

        #expect(vm.errorMessage != nil, "errorMessage must be non-nil after a failed stop")
        #expect(
            !vm.busyComposeProjects.contains(project.id),
            "project must be removed from busyComposeProjects after the action completes"
        )
    }

    // MARK: downService failure surfaces errorMessage

    @Test("downService stop failure sets errorMessage and clears busy flag")
    func downServiceStopFailureSetsErrorMessage() async {
        let containerRuntime = FailingStopMockRuntime()
        let composeRuntime = MockComposeRuntime()
        let vm = ContainersViewModel(
            runtime: containerRuntime,
            composeRuntime: composeRuntime
        )

        let project = makeProject(projectName: "myproj", serviceNames: ["svc"])
        vm.containers = [
            ContainerSummary(
                id: "myproj-svc",
                name: "myproj-svc",
                image: "nginx:latest",
                state: .running,
                status: "Up",
                command: nil,
                createdAt: nil,
                startedAt: nil,
                ports: nil,
                cpuText: nil,
                memoryText: nil,
                imageReference: nil
            ),
        ]

        let task = vm.downService("svc", in: project)
        await task.value

        #expect(vm.errorMessage != nil, "errorMessage must be non-nil after a failed stop")
        #expect(
            !vm.busyComposeProjects.contains(project.id),
            "project must be removed from busyComposeProjects after the action completes"
        )
    }

    // MARK: upProject success clears errorMessage

    @Test("upProject success clears errorMessage and populates lastComposeOutput")
    func upProjectSuccessClearsErrorMessage() async {
        let containerRuntime = MockContainerRuntime()
        let composeRuntime = MockComposeRuntime(containerRuntime: containerRuntime)
        let vm = ContainersViewModel(
            runtime: containerRuntime,
            composeRuntime: composeRuntime
        )
        // Pre-set an error so we can confirm it is cleared.
        vm.errorMessage = "stale error"

        let project = makeProject(projectName: "successapp")
        let task = vm.upProject(project)
        await task.value

        #expect(vm.errorMessage == nil, "errorMessage must be nil after a successful upProject")
        #expect(
            vm.lastComposeOutput != nil,
            "lastComposeOutput should be non-nil after a successful upProject"
        )
        #expect(
            !vm.busyComposeProjects.contains(project.id),
            "project must be removed from busyComposeProjects after the action completes"
        )
    }

    @Test("upProject publishes progress before the action completes")
    func upProjectPublishesLiveProgress() async {
        let containerRuntime = MockContainerRuntime()
        let composeRuntime = MockComposeRuntime(containerRuntime: containerRuntime)
        let vm = ContainersViewModel(
            runtime: containerRuntime,
            composeRuntime: composeRuntime
        )

        let project = makeProject(projectName: "progressapp")
        let task = vm.upProject(project)
        try? await Task.sleep(for: .milliseconds(50))

        #expect(vm.busyComposeProjects.contains(project.id))
        #expect(vm.lastComposeOutput == "Resolving services…")

        await task.value
    }
}

// MARK: - FailingStopMockRuntime

/// A minimal `ContainerRuntime` stub whose `stop` always throws `.commandFailed`.
/// All other methods delegate to a real `MockContainerRuntime` so `refresh` can
/// complete without errors.
private final class FailingStopMockRuntime: ContainerRuntime {

    private let inner = MockContainerRuntime()

    func listContainers() async throws -> [ContainerSummary] {
        try await inner.listContainers()
    }

    func inspect(id: String) async throws -> ContainerInspection {
        try await inner.inspect(id: id)
    }

    func readLog(id: String, source: LogSource, after offset: UInt64?, tail: Int) async throws -> LogChunk {
        try await inner.readLog(id: id, source: source, after: offset, tail: tail)
    }

    func stats(id: String?) async throws -> [ContainerStats] {
        try await inner.stats(id: id)
    }

    func start(id: String) async throws {
        try await inner.start(id: id)
    }

    func stop(id: String) async throws {
        // Always fail — this is the failure mode under test.
        throw ContainerRuntimeError.commandFailed(exitCode: 1, stderr: "stop failed (mock)")
    }

    func kill(id: String) async throws {
        try await inner.kill(id: id)
    }

    func delete(id: String) async throws {
        try await inner.delete(id: id)
    }

    func runContainer(_ request: ContainerRunRequest, progress: @escaping ImageProgressHandler) async throws -> String {
        try await inner.runContainer(request, progress: progress)
    }
    func builderStatus() async throws -> BuilderStatus? { try await inner.builderStatus() }
    func startBuilder(progress: @escaping ImageProgressHandler) async throws { try await inner.startBuilder(progress: progress) }
    func stopBuilder() async throws { try await inner.stopBuilder() }
    func deleteBuilder() async throws { try await inner.deleteBuilder() }

    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview {
        try await inner.prunePreview(kind)
    }

    func startSystem() async throws {
        try await inner.startSystem()
    }

    func stopSystem() async throws {
        try await inner.stopSystem()
    }

    func systemStatus() async throws -> ContainerSystemStatus {
        try await inner.systemStatus()
    }

    func systemSettings() async throws -> ContainerSystemSettings {
        try await inner.systemSettings()
    }

    func updateSystemSettings(_ edits: [SystemSettingEdit]) async throws {
        try await inner.updateSystemSettings(edits)
    }

    func componentVersions() async -> ContainerComponentVersions {
        await inner.componentVersions()
    }

    func listImages() async throws -> [ImageSummary] {
        try await inner.listImages()
    }

    func inspectImage(reference: String) async throws -> ImageInspection {
        try await inner.inspectImage(reference: reference)
    }
    func pullImage(reference: String, progress: @escaping ImageProgressHandler) async throws -> String { reference }
    func tagImage(reference: String, as newReference: String) async throws -> String { newReference }
    func pushImage(reference: String, progress: @escaping ImageProgressHandler) async throws {}
    func saveImages(references: [String], to url: URL) async throws {}
    func loadImages(from url: URL, progress: @escaping ImageProgressHandler) async throws -> [String] { [] }

    func buildImage(_ request: ImageBuildRequest, events: @escaping ImageBuildEventHandler) async throws -> String {
        try await inner.buildImage(request, events: events)
    }

    func deleteImage(reference: String) async throws {
        try await inner.deleteImage(reference: reference)
    }

    func pruneImages() async throws -> Int64 {
        try await inner.pruneImages()
    }

    func removeImagePlatforms(reference: String, platforms: [String]) async throws {
        try await inner.removeImagePlatforms(reference: reference, platforms: platforms)
    }

    func listVolumes() async throws -> [VolumeSummary] {
        try await inner.listVolumes()
    }

    func createVolume(name: String) async throws {
        try await inner.createVolume(name: name)
    }

    func deleteVolume(name: String) async throws {
        try await inner.deleteVolume(name: name)
    }

    func listNetworks() async throws -> [NetworkSummary] {
        try await inner.listNetworks()
    }

    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async throws {
        try await inner.createNetwork(name: name, mode: mode, ipv4Subnet: ipv4Subnet)
    }

    func deleteNetwork(name: String) async throws {
        try await inner.deleteNetwork(name: name)
    }

    func listRegistryLogins() async throws -> [RegistryLogin] {
        try await inner.listRegistryLogins()
    }

    func signInToRegistry(host: String, username: String, password: String) async throws {
        try await inner.signInToRegistry(host: host, username: username, password: password)
    }

    func signOutOfRegistry(host: String) async throws {
        try await inner.signOutOfRegistry(host: host)
    }

    func checkImageUpdate(reference: String, allowKeychainPrompt: Bool) async throws -> ImageUpdateCheck {
        try await inner.checkImageUpdate(reference: reference, allowKeychainPrompt: allowKeychainPrompt)
    }

    func systemInfo() async throws -> ContainerSystemInfo {
        try await inner.systemInfo()
    }

    func systemLogs(last window: SystemLogWindow) async throws -> [SystemLogEntry] {
        try await inner.systemLogs(last: window)
    }

    func recreateContainer(
        id: String, pullFirst: Bool,
        phase: @escaping @Sendable (ContainerRecreation.Phase) -> Void,
        progress: @escaping ImageProgressHandler
    ) async throws {
        try await inner.recreateContainer(id: id, pullFirst: pullFirst, phase: phase, progress: progress)
    }

    func diskUsage() async throws -> DiskUsageSummary {
        try await inner.diskUsage()
    }

    func listDNSDomains() async throws -> [String] {
        try await inner.listDNSDomains()
    }

    func createDNSDomain(_ domain: String) async throws {
        try await inner.createDNSDomain(domain)
    }

    func deleteDNSDomain(_ domain: String) async throws {
        try await inner.deleteDNSDomain(domain)
    }
}
