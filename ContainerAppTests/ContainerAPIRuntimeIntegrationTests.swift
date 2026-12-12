import Testing
import Foundation
@testable import ContainerApp

// MARK: - Availability gate helpers
//
// The whole suite is gated behind a synchronous check so it skips cleanly on
// machines that don't have the `container` CLI installed or where the container
// system service is not running.  Using a synchronous `Process` call here is
// intentional — `ConditionTrait.enabled(if:)` requires a synchronous predicate.
//
// `containerSystemIsAvailable()` is defined in TestSupport.swift and shared with
// other integration suites — it mirrors the runtime's binary discovery order.

// MARK: - Unique container name helper

/// Creates a container name that is unique enough for the test run.
/// Format: phase3-it-<suffix>  (matches the plan spec and passes id validation).
private func uniqueContainerName(suffix: String) -> String {
    "phase3-it-\(suffix)"
}

// MARK: - Direct CLI helper (used to create/destroy scratch containers)

/// Runs `container <arguments>` synchronously and returns the exit code.
/// Uses the same binary discovery as the availability gate so Homebrew-path
/// machines work without modification.
/// Used for setup/teardown where async concurrency is not needed.
@discardableResult
private func runCLI(_ arguments: [String]) -> Int32 {
    guard let binaryPath = discoverContainerBinaryPath() else { return 127 }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binaryPath)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError  = FileHandle.nullDevice
    try? process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

// MARK: - Integration suite

/// Integration tests that exercise `ContainerAPIRuntime` against the real
/// Apple `container` system service.
///
/// The entire suite is gated with `.enabled(if:)` so it skips cleanly on
/// machines where the service is not available (e.g. CI environments).
///
/// The suite is `.serialized` because it shares scratch containers — CLI
/// operations against the same service are not snapshot-isolated.
@Suite(
    "ContainerAPIRuntime integration",
    .enabled(if: containerSystemIsAvailable(), "container system is not available"),
    .serialized
)
struct ContainerAPIRuntimeIntegrationTests {

    // MARK: Shared runtime

    /// A fresh `ContainerAPIRuntime` connected to the running apiserver.
    private let runtime = ContainerAPIRuntime()

    // MARK: - Builder

    /// Reads the builder's status and checks it agrees with the container list. Read-only:
    /// stopping or deleting the developer's builder would throw away their build cache.
    @Test("builderStatus matches the buildkit container", .timeLimit(.minutes(1)))
    func builderStatus() async throws {
        let status = try await runtime.builderStatus()
        let listed = try await runtime.listContainers().first { $0.id == BuilderStatus.containerID }
        #expect((status == nil) == (listed == nil))
        if let status, let listed {
            #expect((status.state == .running) == (listed.state == .running))
            #expect(status.cpus > 0 && status.memoryBytes > 0)
            #expect(!status.image.isEmpty)
            #expect((status.address != nil) == (status.state == .running))
        }
    }

    // MARK: - Test 1: Full lifecycle

    /// Creates a scratch container, exercises every major runtime method against
    /// it, then deletes it.
    ///
    /// Lifecycle: run → list (running) → logs → inspect → stats → stop → list (stopped)
    /// → start → list (running) → stop → delete → gone.
    ///
    /// Only the prune *preview* is checked (read-only): pruning deletes **every**
    /// stopped container on the machine, not just this test's.
    @Test("Lifecycle: run → list → logs → inspect → stats → stop → start → delete", .timeLimit(.minutes(2)))
    func lifecycle() async throws {
        let name = uniqueContainerName(suffix: "1")

        // Teardown: forcibly delete the container even if the test fails.
        defer { runCLI(["delete", "--force", name]) }

        // --- Setup: create the container via the CLI directly ---
        let runCode = runCLI([
            "run", "-d", "--name", name,
            "alpine:latest", "sleep", "120",
        ])
        #expect(runCode == 0, "container run should succeed (exit 0), got \(runCode)")

        // Give the daemon a moment to register the container.
        try await Task.sleep(for: .seconds(2))

        // --- 1. listContainers() contains it with state .running ---
        let containersAfterRun = try await runtime.listContainers()
        let found = containersAfterRun.first(where: { $0.id == name })
        let container = try #require(found, "Container '\(name)' should appear in list after run")
        #expect(container.state == .running,
                "Container '\(name)' should be running, got \(container.state)")

        // --- 2. both logs read, and following from the returned offset works ---
        let output = try await runtime.readLog(id: name, source: .output, after: nil, tail: 50)
        let more = try await runtime.readLog(id: name, source: .output, after: output.offset, tail: 50)
        #expect(!more.restarted && more.offset >= output.offset)
        let boot = try await runtime.readLog(id: name, source: .boot, after: nil, tail: 50)
        #expect(!boot.lines.isEmpty, "The VM boot log should have lines")

        // --- 3. inspect(id:) returns a string containing the container name ---
        let inspectOutput = try await runtime.inspect(id: name)
        #expect(inspectOutput.json.contains(name),
                "inspect output should contain the container name '\(name)'")

        // --- 3b. stats(id:) for this container and as part of the running set ---
        let ownStats = try await runtime.stats(id: name)
        #expect(ownStats.first?.id == name)
        let allStats = try await runtime.stats(id: nil)
        #expect(allStats.contains(where: { $0.id == name }),
                "stats(id: nil) should include running container '\(name)'")

        // --- 4. stop(id:) ---
        try await runtime.stop(id: name)

        // Give the daemon a moment to update state.
        try await Task.sleep(for: .seconds(2))

        // --- 5. list shows the container with state != .running ---
        let containersAfterStop = try await runtime.listContainers()
        let stoppedContainer = containersAfterStop.first(where: { $0.id == name })
        let sc = try #require(stoppedContainer, "Container '\(name)' should still appear after stop")
        #expect(sc.state != .running,
                "Container '\(name)' should not be running after stop, got \(sc.state)")

        // --- 5b. the prune preview lists it with the space its folder takes ---
        let preview = try await runtime.prunePreview(.stoppedContainers)
        let candidate = try #require(preview.candidates.first(where: { $0.id == name }),
                                     "Stopped container '\(name)' should be a prune candidate")
        #expect((candidate.sizeBytes ?? 0) > 0, "The prune preview should measure '\(name)' on disk")

        // --- 6. start(id:) brings it back ---
        try await runtime.start(id: name)

        try await Task.sleep(for: .seconds(2))

        let containersAfterStart = try await runtime.listContainers()
        let restarted = try #require(containersAfterStart.first(where: { $0.id == name }),
                                     "Container '\(name)' should appear after start")
        #expect(restarted.state == .running,
                "Container '\(name)' should be running after start, got \(restarted.state)")

        // --- 7. stop + delete(id:) ---
        try await runtime.stop(id: name)
        try await Task.sleep(for: .seconds(1))
        try await runtime.delete(id: name)

        try await Task.sleep(for: .seconds(1))

        // --- 8. listContainers() no longer contains it ---
        let containersAfterDelete = try await runtime.listContainers()
        let stillPresent = containersAfterDelete.contains(where: { $0.id == name })
        #expect(!stillPresent, "Container '\(name)' should be gone after delete")
    }

    // MARK: - Test: Image list + inspect (read-only)

    /// Verifies that `listImages()` decodes without throwing and, when at least
    /// one image is present, that `inspectImage(reference:)` on the first element
    /// returns a non-empty string that contains that reference (or at least valid JSON).
    ///
    /// Destructive image operations (delete, prune) are intentionally **not** tested
    /// to avoid mutating the developer's real image store.
    @Test("listImages decodes without throwing; inspectImage returns non-empty JSON", .timeLimit(.minutes(1)))
    func imageListAndInspect() async throws {
        // --- 1. listImages() decodes without throwing ---
        let images = try await runtime.listImages()
        // A clean system may have zero images — that is still a valid decode.
        _ = images  // silence "result unused" warning

        // --- 2. inspectImage on the first element (when at least one image exists) ---
        if let first = images.first {
            let inspection = try await runtime.inspectImage(reference: first.reference)
            let json = inspection.json
            #expect(!inspection.details.platforms.isEmpty,
                    "inspectImage should report at least one platform for '\(first.reference)'")
            #expect(!json.isEmpty,
                    "inspectImage should return a non-empty string for '\(first.reference)'")
            // The raw JSON must at least contain the reference string we passed in,
            // or a well-known JSON marker confirming it is structured output.
            let looksLikeJSON = json.contains("{") && json.contains("}")
            #expect(looksLikeJSON,
                    "inspectImage output should look like JSON (contain '{' and '}') for '\(first.reference)'")
        }
    }

    // MARK: - Test: Image build

    /// Builds a throwaway image from a two-line Dockerfile in the BuildKit builder
    /// (started on demand), checks it's listed and that the output was captured, then
    /// deletes that one image. Nothing else is deleted or pruned.
    @Test("buildImage builds, tags and lists an image", .timeLimit(.minutes(10)))
    func buildImage() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "ContainerAppBuildTest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let dockerfile = folder.appending(path: "Dockerfile")
        try "FROM alpine:3.23\nARG MSG=unset\nRUN echo \"$MSG\" > /msg\nCMD [\"cat\", \"/msg\"]\n"
            .write(to: dockerfile, atomically: true, encoding: .utf8)

        let tag = "\(uniqueContainerName(suffix: "build")):1"
        let request = ImageBuildRequest(
            contextDirectory: folder, dockerfile: dockerfile, tag: tag,
            platforms: ["linux/arm64"], buildArgs: ["MSG=hello"], noCache: true
        )
        let collected = BuildEventCollector()
        let reference = try await runtime.buildImage(request) { collected.add($0) }
        defer { runCLI(["image", "delete", reference]) }

        #expect(reference.hasSuffix(tag))
        let images = try await runtime.listImages()
        #expect(images.contains { $0.reference == reference }, "The built image should be listed")
        let events = collected.events
        #expect(events.contains(.step("Unpacking built image")))
        var screen = BuildOutputScreen()
        for case .output(let data) in events { screen.feed(data) }
        #expect(screen.text.contains("RUN echo"), "BuildKit's output should be captured")
    }

    // MARK: - Test: Volume lifecycle

    /// Creates, lists, previews and deletes a scratch volume of its own. Only that
    /// volume is ever deleted; the unused-volume preview is read-only.
    @Test("Volume lifecycle: create, list, prune preview, delete", .timeLimit(.minutes(1)))
    func volumeLifecycle() async throws {
        let name = uniqueContainerName(suffix: "volume")
        try? await runtime.deleteVolume(name: name)

        try await runtime.createVolume(name: name)
        let volume = try #require(try await runtime.listVolumes().first(where: { $0.name == name }),
                                  "Volume '\(name)' should be listed after create")
        #expect(!volume.isInUse)
        #expect(volume.format == "ext4")

        let preview = try await runtime.prunePreview(.unusedVolumes)
        #expect(preview.candidates.contains { $0.id == name && $0.category == .volumes },
                "An unused volume should be a prune candidate")

        try await runtime.deleteVolume(name: name)
        #expect(!(try await runtime.listVolumes()).contains { $0.name == name })

        await #expect(throws: ContainerRuntimeError.self) {
            try await runtime.deleteVolume(name: name)
        }
    }

    // MARK: - Test: Network lifecycle

    /// Creates, lists, previews and deletes a scratch network of its own. Only that
    /// network is ever deleted; the unused-network preview is read-only.
    @Test("Network lifecycle: create, list, prune preview, delete", .timeLimit(.minutes(1)))
    func networkLifecycle() async throws {
        let name = uniqueContainerName(suffix: "network")
        try? await runtime.deleteNetwork(name: name)

        try await runtime.createNetwork(name: name, mode: .hostOnly, ipv4Subnet: nil)
        let networks = try await runtime.listNetworks()
        let network = try #require(networks.first(where: { $0.name == name }),
                                   "Network '\(name)' should be listed after create")
        #expect(network.mode == .hostOnly)
        #expect(!network.isBuiltin && !network.isInUse)
        #expect(network.ipv4Subnet.contains("/"))
        #expect(networks.contains { $0.isBuiltin }, "The built-in network should be listed")

        let preview = try await runtime.prunePreview(.unusedNetworks)
        #expect(preview.candidates.contains { $0.id == name && $0.category == .networks })
        #expect(!preview.candidates.contains { candidate in networks.contains { $0.isBuiltin && $0.name == candidate.id } })

        try await runtime.deleteNetwork(name: name)
        #expect(!(try await runtime.listNetworks()).contains { $0.name == name })
    }

    // MARK: - Test: Missing container

    @Test("Operations on an unknown container throw notFound", .timeLimit(.minutes(1)))
    func unknownContainer() async throws {
        let name = uniqueContainerName(suffix: "missing")
        await #expect(throws: ContainerRuntimeError.self) {
            try await runtime.inspect(id: name)
        }
        do {
            try await runtime.stop(id: name)
            Issue.record("stop on a missing container should throw")
        } catch let error as ContainerRuntimeError {
            guard case .notFound(let id) = error else {
                Issue.record("Expected notFound, got \(error)")
                return
            }
            #expect(id == name)
        }
    }

    // MARK: - Test: System status

    /// Reads the Keychain and asks a real registry, but never saves or deletes a login:
    /// the developer's own logins must stay as they are.
    @Test("Registry logins list, and a wrong password is refused without saving", .timeLimit(.minutes(1)))
    func registryLogins() async throws {
        let before = try await runtime.listRegistryLogins()
        let host = "ghcr.io"
        guard !before.contains(where: { $0.host == host }) else { return }

        let error = await #expect(throws: ContainerRuntimeError.self) {
            try await runtime.signInToRegistry(
                host: host, username: "container-app-test-\(UUID().uuidString.prefix(8))", password: "not-a-token")
        }
        #expect(error?.localizedDescription.contains("turned down") == true, "\(String(describing: error?.localizedDescription))")
        let after = try await runtime.listRegistryLogins()
        #expect(after.map(\.host) == before.map(\.host))
    }

    @Test("systemStatus reports running while the apiserver is up", .timeLimit(.minutes(1)))
    func systemStatusRunning() async throws {
        #expect(try await runtime.systemStatus() == .running)
    }

    @Test("systemSettings reads the running system's configuration", .timeLimit(.minutes(1)))
    func systemSettingsReadable() async throws {
        let settings = try await runtime.systemSettings()
        #expect(settings.containers.cpus >= 1)
        #expect(settings.containers.memoryBytes > 0)
        #expect(!settings.registryDomain.isEmpty)
        #expect(settings.configFileURL.lastPathComponent == "config.toml")
    }

    // MARK: - Test 2: Kill + delete

    /// Creates a second scratch container, kills it (SIGKILL), verifies it is
    /// no longer running, then deletes it directly and verifies it is gone.
    @Test("Kill + delete: run → kill → list (not running) → delete → gone", .timeLimit(.minutes(2)))
    func killAndDelete() async throws {
        let name = uniqueContainerName(suffix: "2")

        // Teardown: forcibly delete the container even if the test fails.
        defer { runCLI(["delete", "--force", name]) }

        // --- Setup: create the container via the CLI directly ---
        let runCode = runCLI([
            "run", "-d", "--name", name,
            "alpine:latest", "sleep", "120",
        ])
        #expect(runCode == 0, "container run should succeed (exit 0), got \(runCode)")

        try await Task.sleep(for: .seconds(2))

        // Verify it's running before we kill it.
        let listBeforeKill = try await runtime.listContainers()
        let beforeKill = try #require(
            listBeforeKill.first(where: { $0.id == name }),
            "Container '\(name)' should appear in list before kill"
        )
        #expect(beforeKill.state == .running,
                "Container '\(name)' should be running before kill, got \(beforeKill.state)")

        // --- kill(id:) ---
        try await runtime.kill(id: name)

        try await Task.sleep(for: .seconds(2))

        // --- list shows not running ---
        let listAfterKill = try await runtime.listContainers()
        let afterKill = listAfterKill.first(where: { $0.id == name })
        let ak = try #require(afterKill, "Container '\(name)' should still appear after kill")
        #expect(ak.state != .running,
                "Container '\(name)' should not be running after kill, got \(ak.state)")

        // --- delete(id:) ---
        try await runtime.delete(id: name)

        try await Task.sleep(for: .seconds(1))

        // --- gone from list ---
        let listAfterDelete = try await runtime.listContainers()
        let stillPresent = listAfterDelete.contains(where: { $0.id == name })
        #expect(!stillPresent, "Container '\(name)' should be gone after delete")
    }

    // MARK: - Run

    /// Runs a scratch container through `runContainer` with a command, environment,
    /// label and published port, checks it runs with them, that its name can't be
    /// taken twice, then deletes it.
    @Test("runContainer creates and starts a container like container run -d", .timeLimit(.minutes(3)))
    func runContainer() async throws {
        let name = uniqueContainerName(suffix: "run")
        defer { runCLI(["delete", "--force", name]) }
        let hostPort = Int.random(in: 40_000...49_000)
        let request = ContainerRunRequest(
            image: "alpine:latest",
            name: name,
            arguments: ["sh", "-c", "echo \"hello $GREETING\"; sleep 120"],
            environment: ["GREETING=app"],
            publishedPorts: ["127.0.0.1:\(hostPort):80"],
            labels: ["com.opensoutheners.test=run"]
        )
        let steps = StepCollector()

        let id = try await runtime.runContainer(request) { steps.add($0.step) }
        #expect(id == name)
        #expect(steps.all.contains("Starting container"))

        let container = try #require(try await runtime.listContainers().first { $0.id == name })
        #expect(container.state == .running)
        #expect(container.ports?.contains("\(hostPort)") == true)

        let inspection = try await runtime.inspect(id: name)
        #expect(inspection.json.contains("GREETING=app"))
        #expect(inspection.json.contains("com.opensoutheners.test"))

        try await Task.sleep(for: .seconds(1))
        let log = try await runtime.readLog(id: name, source: .output, after: nil, tail: 10)
        #expect(log.lines.contains("hello app"))

        await #expect(throws: ContainerRuntimeError.self) {
            _ = try await runtime.runContainer(request) { _ in }
        }
    }
}

extension ContainerAPIRuntimeIntegrationTests {

    /// Asks Docker Hub about alpine:latest (a manifest HEAD; nothing is pulled) and
    /// expects an answer: the comparable digest must match when the tag hasn't moved.
    @Test("checkImageUpdate asks the registry about a pulled tag", .timeLimit(.minutes(1)))
    func imageUpdateCheck() async throws {
        let runtime = ContainerAPIRuntime()
        let reference = "docker.io/library/alpine:latest"
        guard try await runtime.listImages().contains(where: { $0.reference == reference }) else { return }
        let check = try await runtime.checkImageUpdate(reference: reference, allowKeychainPrompt: false)
        #expect(check.localDigest.hasPrefix("sha256:"))
        if case .unavailable(let reason) = check.outcome {
            Issue.record("Docker Hub didn't answer: \(reason)")
        }
    }

    /// Recreates a scratch container from the image it already has and checks it
    /// comes back running under the same name with the same settings.
    @Test("recreateContainer replaces a container and keeps its settings", .timeLimit(.minutes(3)))
    func recreate() async throws {
        let runtime = ContainerAPIRuntime()
        let name = uniqueContainerName(suffix: "recreate")
        defer { runCLI(["delete", "--force", name]) }
        let request = ContainerRunRequest(
            image: "alpine:latest",
            name: name,
            arguments: ["sleep", "300"],
            environment: ["GREETING=recreated"],
            labels: ["com.opensoutheners.test=recreate"]
        )
        _ = try await runtime.runContainer(request) { _ in }
        let before = try #require(try await runtime.listContainers().first { $0.id == name })

        let phases = StepCollector()
        try await runtime.recreateContainer(id: name, pullFirst: false, phase: { phases.add($0.rawValue) }, progress: { _ in })

        #expect(phases.all.contains(ContainerRecreation.Phase.replacing.rawValue))
        #expect(phases.all.contains(ContainerRecreation.Phase.starting.rawValue))
        let after = try #require(try await runtime.listContainers().first { $0.id == name })
        #expect(after.state == .running)
        #expect(after.imageDigest == before.imageDigest)
        #expect(after.createdAt != before.createdAt)
        let inspection = try await runtime.inspect(id: name)
        #expect(inspection.json.contains("GREETING=recreated"))
        #expect(inspection.json.contains("com.opensoutheners.test"))
    }

    @Test("runContainer can create without starting, with advanced options", .timeLimit(.minutes(3)))
    func createOnlyWithAdvancedOptions() async throws {
        let runtime = ContainerAPIRuntime()
        let name = uniqueContainerName(suffix: "create")
        defer { runCLI(["delete", "--force", name]) }
        var request = ContainerRunRequest(image: "alpine:latest", name: name, arguments: ["sleep", "300"])
        request.startAfterCreate = false
        request.tmpfs = ["/scratch:size=16m"]
        request.ulimits = ["nofile=1024:2048"]
        request.capDrop = ["CAP_NET_RAW"]
        request.dnsSearchDomains = ["example.test"]
        request.networkAliases = ["created-alias"]
        request.shmSize = "32M"
        _ = try await runtime.runContainer(request) { _ in }

        let created = try #require(try await runtime.listContainers().first { $0.id == name })
        #expect(created.state != .running)
        let json = try await runtime.inspect(id: name).json
        #expect(json.contains("/scratch"))
        #expect(json.contains("example.test"))
        #expect(json.contains("created-alias"))

        try await runtime.start(id: name)
        let started = try #require(try await runtime.listContainers().first { $0.id == name })
        #expect(started.state == .running)
    }

    @Test("systemInfo and systemLogs read the running system", .timeLimit(.minutes(1)))
    func systemPage() async throws {
        let runtime = ContainerAPIRuntime()
        let info = try await runtime.systemInfo()
        #expect(!info.servicesVersion.isEmpty)
        #expect(info.properties.contains("[vminit]"))
        #expect(info.kernelVersion != nil)
        // Reading the log works even when it's quiet; only check it doesn't fail.
        _ = try await runtime.systemLogs(last: .fiveMinutes)
    }
}

/// Collects progress steps from the runtime's threads.
private final class StepCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ step: String) { lock.withLock { stored.append(step) } }
    var all: [String] { lock.withLock { stored } }
}

/// Collects build events from the builder's threads.
private final class BuildEventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ImageBuildEvent] = []

    func add(_ event: ImageBuildEvent) {
        lock.withLock { stored.append(event) }
    }

    var events: [ImageBuildEvent] { lock.withLock { stored } }
}
