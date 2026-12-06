import Foundation
import Testing
@testable import ContainerApp

/// Records every command a `ContainerComposeCLIRuntime` runs instead of running it.
private final class RecordingRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []

    var calls: [[String]] { lock.withLock { recorded } }

    func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]?,
        currentDirectoryURL: URL?,
        outputHandler: ProcessOutputHandler?
    ) async throws -> ProcessResult {
        lock.withLock { recorded.append(arguments) }
        return ProcessResult(stdout: "ok", stderr: "", exitCode: 0)
    }
}

private let profiledYAML = """
services:
  db:
    image: postgres:17
  web:
    image: nginx:latest
    depends_on: [db]
  debug:
    image: busybox:latest
    profiles: [debug]
  seed:
    image: alpine:3
    profiles: [tools, debug]
"""

private func profiledProject(active: [String] = []) throws -> ComposeProject {
    var project = try ComposeFileParser.parse(
        text: profiledYAML,
        fileURL: URL(fileURLWithPath: "/tmp/shop/compose.yml")
    )
    project.activeProfiles = active
    return project
}

@Suite("Compose profiles")
struct ComposeProfilesTests {

    @Test("Profiles are read per service and listed once, sorted")
    func parsesProfiles() throws {
        let project = try profiledProject()
        #expect(project.serviceProfiles["debug"] == ["debug"])
        #expect(project.serviceProfiles["seed"] == ["tools", "debug"])
        #expect(project.serviceProfiles["web"] == nil)
        #expect(project.profiles == ["debug", "tools"])
    }

    @Test("Without active profiles only services without profiles are enabled")
    func enabledWithoutProfiles() throws {
        let project = try profiledProject()
        #expect(project.enabledServiceNames == ["db", "web"])
        #expect(project.profileArguments(for: []) == [])
    }

    @Test("An active profile enables every service that lists it")
    func enabledWithProfile() throws {
        let project = try profiledProject(active: ["debug"])
        #expect(project.enabledServiceNames == ["db", "web", "debug", "seed"])
        #expect(project.profileArguments(for: []) == ["--profile", "debug"])
    }

    @Test("Naming a disabled service adds its own profiles, once each")
    func namedServiceAddsProfiles() throws {
        let project = try profiledProject(active: ["tools"])
        #expect(project.profileArguments(for: ["debug", "seed"]) == ["--profile", "tools", "--profile", "debug"])
    }

    @Test("Up, build and pull pass the file and the profiles before the subcommand")
    func cliArguments() async throws {
        let runner = RecordingRunner()
        let runtime = ContainerComposeCLIRuntime(
            runner: runner,
            executableOverride: URL(fileURLWithPath: "/usr/bin/true")
        )
        let project = try profiledProject(active: ["debug"])

        _ = try await runtime.up(project: project, services: [], rebuild: true, noCache: false) { _ in }
        _ = try await runtime.build(project: project, services: ["web"], noCache: true) { _ in }
        _ = try await runtime.pull(project: project, services: [], progress: { _ in })
        _ = try await runtime.pull(project: try profiledProject(), services: ["seed"], progress: { _ in })

        #expect(runner.calls == [
            ["-f", "compose.yml", "--profile", "debug", "up", "-d", "-b"],
            ["-f", "compose.yml", "--profile", "debug", "build", "--no-cache", "web"],
            ["-f", "compose.yml", "--profile", "debug", "pull"],
            ["-f", "compose.yml", "--profile", "tools", "--profile", "debug", "pull", "seed"],
        ])
    }
}

@Suite("Compose active profiles store")
struct ComposeActiveProfilesStoreTests {

    private func makeStore() -> ComposeProjectStore {
        let suiteName = "com.opensoutheners.ContainerAppTests.ComposeActiveProfilesStoreTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        return ComposeProjectStore(defaults: UserDefaults(suiteName: suiteName)!)
    }

    @Test("Active profiles are saved per project and forgotten with it")
    func savesPerProject() {
        let store = makeStore()
        store.add(URL(fileURLWithPath: "/tmp/a/compose.yml"))
        store.setActiveProfiles(["debug"], for: "/tmp/a/compose.yml")
        store.setActiveProfiles(["tools"], for: "/tmp/b/compose.yml")

        #expect(store.activeProfiles(for: "/tmp/a/compose.yml") == ["debug"])
        #expect(store.activeProfiles(for: "/tmp/b/compose.yml") == ["tools"])

        store.remove(id: "/tmp/a/compose.yml")
        #expect(store.activeProfiles(for: "/tmp/a/compose.yml").isEmpty)
        #expect(store.activeProfiles(for: "/tmp/b/compose.yml") == ["tools"])
    }
}

@MainActor
@Suite("Compose pull and profiles in the view model")
struct ComposePullViewModelTests {

    @Test("Pulling a project reports the enabled services")
    func pullProject() async throws {
        let suiteName = "com.opensoutheners.ContainerAppTests.ComposePullViewModelTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        let store = ComposeProjectStore(defaults: UserDefaults(suiteName: suiteName)!)
        let model = ContainersViewModel(
            runtime: MockContainerRuntime(),
            composeRuntime: MockComposeRuntime(),
            composeStore: store
        )
        let project = try profiledProject()
        model.composeProjects = [project]

        await model.pullProject(project).value
        #expect(model.lastComposeOutput?.contains("Pulling db") == true)
        #expect(model.lastComposeOutput?.contains("debug") == false)
    }

    @Test("Turning a profile on saves it and applies it to the project")
    func toggleProfile() throws {
        let suiteName = "com.opensoutheners.ContainerAppTests.ComposeProfileToggleTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        let store = ComposeProjectStore(defaults: UserDefaults(suiteName: suiteName)!)
        let model = ContainersViewModel(
            runtime: MockContainerRuntime(),
            composeRuntime: MockComposeRuntime(),
            composeStore: store
        )
        let project = try profiledProject()
        model.composeProjects = [project]

        model.setProfile("debug", active: true, in: project)
        #expect(store.activeProfiles(for: project.id) == ["debug"])
        #expect(model.composeProjects.first?.activeProfiles == ["debug"])

        model.setProfile("debug", active: false, in: project)
        #expect(store.activeProfiles(for: project.id).isEmpty)
        #expect(model.composeProjects.first?.activeProfiles.isEmpty == true)
    }
}
