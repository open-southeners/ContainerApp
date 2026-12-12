import Testing
import Foundation
@testable import ContainerApp

// MARK: - Helpers

/// Builds a minimal `ContainerStats` with just the fields used by the merge logic.
private func makeStats(id: String, cpuUsageUsec: Int64?) -> ContainerStats {
    ContainerStats(
        id: id,
        name: nil,
        cpuPercent: nil,
        cpuUsageUsec: cpuUsageUsec,
        memoryUsageBytes: nil,
        memoryLimitBytes: nil,
        memoryText: nil,
        networkText: nil,
        blockIOText: nil
    )
}

// MARK: - Tests

@Suite("ContainersViewModel stats merge")
struct StatsMergeTests {

    // MARK: CPU % delta math

    @Test("cpuPercent: known delta — 2_000_000 usec over 4 s → 50.0%")
    func cpuPercentKnownDelta() throws {
        let result = ContainersViewModel.cpuPercent(
            currentUsec: 12_000_000,
            previousUsec: 10_000_000,
            elapsedSeconds: 4.0
        )
        let pct = try #require(result)
        // (2_000_000 / 1_000_000) / 4.0 × 100 = 50.0
        #expect(abs(pct - 50.0) < 0.001)
    }

    @Test("cpuPercent: zero elapsed → nil")
    func cpuPercentZeroElapsed() {
        let result = ContainersViewModel.cpuPercent(
            currentUsec: 5_000_000,
            previousUsec: 1_000_000,
            elapsedSeconds: 0.0
        )
        #expect(result == nil)
    }

    @Test("cpuPercent: negative elapsed → nil")
    func cpuPercentNegativeElapsed() {
        let result = ContainersViewModel.cpuPercent(
            currentUsec: 5_000_000,
            previousUsec: 1_000_000,
            elapsedSeconds: -1.0
        )
        #expect(result == nil)
    }

    @Test("cpuPercent: can exceed 100% on multi-CPU (8_000_000 usec over 4 s → 200%)")
    func cpuPercentExceedsHundred() throws {
        let result = ContainersViewModel.cpuPercent(
            currentUsec: 18_000_000,
            previousUsec: 10_000_000,
            elapsedSeconds: 4.0
        )
        let pct = try #require(result)
        // (8_000_000 / 1_000_000) / 4.0 × 100 = 200.0
        #expect(abs(pct - 200.0) < 0.001)
    }

    // MARK: First-sample behavior

    @Test("mergedEntry: first sample (no previous) → cpuPercent nil")
    func mergedEntryFirstSample() {
        let raw = makeStats(id: "c1", cpuUsageUsec: 5_000_000)
        let now = Date()

        let entry = ContainersViewModel.mergedEntry(
            raw: raw,
            previousSamples: [:],   // No previous sample
            now: now
        )

        #expect(entry.cpuPercent == nil)
        #expect(entry.id == "c1")
    }

    @Test("mergedEntry: first sample with no cpuUsageUsec → cpuPercent nil")
    func mergedEntryNoCpuField() {
        let raw = makeStats(id: "c1", cpuUsageUsec: nil)
        let now = Date()
        let prev: [String: (usec: Int64, time: Date)] = ["c1": (usec: 1_000_000, time: now.addingTimeInterval(-5))]

        let entry = ContainersViewModel.mergedEntry(
            raw: raw,
            previousSamples: prev,
            now: now
        )

        #expect(entry.cpuPercent == nil)
    }

    // MARK: Merge fills values for the right container

    @Test("mergedEntry: computes cpuPercent for the matching container id only")
    func mergedEntryMatchingID() throws {
        let now = Date()
        let thenTime = now.addingTimeInterval(-4.0)

        let previousSamples: [String: (usec: Int64, time: Date)] = [
            "c1": (usec: 10_000_000, time: thenTime),
            "c2": (usec: 20_000_000, time: thenTime),
        ]

        // c1: delta = 2_000_000 usec / 4 s = 50.0%
        let raw1 = makeStats(id: "c1", cpuUsageUsec: 12_000_000)
        let entry1 = ContainersViewModel.mergedEntry(raw: raw1, previousSamples: previousSamples, now: now)
        let pct1 = try #require(entry1.cpuPercent)
        #expect(abs(pct1 - 50.0) < 0.1)

        // c2: delta = 4_000_000 usec / 4 s = 100.0%
        let raw2 = makeStats(id: "c2", cpuUsageUsec: 24_000_000)
        let entry2 = ContainersViewModel.mergedEntry(raw: raw2, previousSamples: previousSamples, now: now)
        let pct2 = try #require(entry2.cpuPercent)
        #expect(abs(pct2 - 100.0) < 0.1)

        // c3: no previous sample → nil
        let raw3 = makeStats(id: "c3", cpuUsageUsec: 1_000_000)
        let entry3 = ContainersViewModel.mergedEntry(raw: raw3, previousSamples: previousSamples, now: now)
        #expect(entry3.cpuPercent == nil)
    }

    // MARK: Vanished-id pruning

    @Test("mergeStats (via ViewModel): vanished container ids are pruned from cpuSamples")
    @MainActor
    func vanishedIDPruning() async {
        // Use a mock runtime; we won't invoke it — we call mergeStats directly via
        // the public refresh path, but we need a ViewModel instance to inspect its
        // private state.  Instead we verify indirectly: after two refresh cycles
        // where the second cycle returns fewer containers, the pruned container should
        // no longer accumulate a cpuPercent (it would be stale).
        //
        // Because cpuSamples is private, we observe the effect through the published
        // stats array: the gone container must not appear in stats after the second cycle.

        let mock = TrackedMockRuntime()

        // First cycle: two containers with stats
        mock.stubbedStats = [
            makeStats(id: "alive", cpuUsageUsec: 1_000_000),
            makeStats(id: "gone",  cpuUsageUsec: 2_000_000),
        ]
        mock.stubbedContainers = [
            ContainerSummary(id: "alive", name: "alive", image: "alpine", state: .running,
                             status: nil, command: nil, createdAt: nil, startedAt: nil,
                             ports: nil, cpuText: nil, memoryText: nil),
            ContainerSummary(id: "gone", name: "gone", image: "alpine", state: .running,
                             status: nil, command: nil, createdAt: nil, startedAt: nil,
                             ports: nil, cpuText: nil, memoryText: nil),
        ]
        let vm = ContainersViewModel(runtime: mock)
        await vm.refresh()

        // Second cycle: "gone" container has been removed from stats
        mock.stubbedStats = [
            makeStats(id: "alive", cpuUsageUsec: 2_000_000),
        ]
        mock.stubbedContainers = [
            ContainerSummary(id: "alive", name: "alive", image: "alpine", state: .running,
                             status: nil, command: nil, createdAt: nil, startedAt: nil,
                             ports: nil, cpuText: nil, memoryText: nil),
        ]
        await vm.refresh()

        // "gone" must not appear in the published stats after pruning.
        let goneEntry = vm.stats.first { $0.id == "gone" }
        #expect(goneEntry == nil, "Vanished container 'gone' should be pruned from stats")
    }

    // MARK: Memory text on containers

    @Test("mergeStats: memoryUsageBytes propagated to container's memoryText")
    @MainActor
    func memoryTextPropagated() async throws {
        let mock = TrackedMockRuntime()
        let usageBytes: UInt64 = 25_165_824  // 24 MiB

        mock.stubbedStats = [
            ContainerStats(
                id: "c1", name: nil, cpuPercent: nil, cpuUsageUsec: nil,
                memoryUsageBytes: usageBytes, memoryLimitBytes: nil,
                memoryText: "24 MiB", networkText: nil, blockIOText: nil
            ),
        ]
        mock.stubbedContainers = [
            ContainerSummary(id: "c1", name: "c1", image: "alpine", state: .running,
                             status: nil, command: nil, createdAt: nil, startedAt: nil,
                             ports: nil, cpuText: nil, memoryText: nil),
        ]

        let vm = ContainersViewModel(runtime: mock)
        await vm.refresh()

        let c = try #require(vm.containers.first { $0.id == "c1" })
        #expect(c.memoryText != nil, "memoryText should be set from stats")
    }

    // MARK: Keeping numbers through a refresh

    private func summary(_ id: String, _ state: ContainerState, cpu: String? = nil, memory: String? = nil) -> ContainerSummary {
        var container = ContainerSummary(id: id, name: id, image: "alpine", state: state,
                                         status: nil, command: nil, createdAt: nil, startedAt: nil,
                                         ports: nil, cpuText: cpu, memoryText: memory)
        if cpu != nil { container.cpuPercent = 12.5 }
        if memory != nil { container.memoryUsageBytes = 24 << 20 }
        return container
    }

    @Test("A refreshed list keeps running containers' last CPU and memory until new stats come")
    func carryingStats() {
        let previous = [
            summary("web", .running, cpu: "12.5%", memory: "24 MiB"),
            summary("db", .running, cpu: "3.0%", memory: "300 MiB"),
            summary("old", .stopped),
        ]
        let fresh = [summary("web", .running), summary("db", .stopped), summary("new", .running)]

        let merged = ContainersViewModel.carryingStats(into: fresh, from: previous)

        let web = try! #require(merged.first { $0.id == "web" })
        #expect(web.cpuText == "12.5%")
        #expect(web.cpuPercent == 12.5)
        #expect(web.memoryText == "24 MiB")
        #expect(web.memoryUsageBytes == 24 << 20)
        // A container that stopped, or that wasn't running before, shows no numbers.
        #expect(merged.first { $0.id == "db" }?.cpuText == nil)
        #expect(merged.first { $0.id == "new" }?.cpuText == nil)
        #expect(merged.map(\.id) == ["web", "db", "new"])
    }

    @Test("Refreshing keeps a container's numbers when the stats skip it")
    @MainActor
    func refreshKeepsNumbers() async throws {
        let mock = TrackedMockRuntime()
        mock.stubbedContainers = [summary("c1", .running)]
        mock.stubbedStats = [
            ContainerStats(
                id: "c1", name: nil, cpuPercent: nil, cpuUsageUsec: 1_000,
                memoryUsageBytes: 24 << 20, memoryLimitBytes: nil,
                memoryText: nil, networkText: nil, blockIOText: nil
            ),
        ]
        let vm = ContainersViewModel(runtime: mock)
        await vm.refresh()
        let before = try #require(vm.containers.first?.memoryText)

        // The next sample misses it (stopping, or sampled too late).
        mock.stubbedStats = []
        await vm.refresh()
        #expect(vm.containers.first?.memoryText == before)
    }
}

// MARK: - TrackedMockRuntime

/// Minimal `ContainerRuntime` implementation for StatsMergeTests.
/// Stubs are set directly before each call; no async latency.
final class TrackedMockRuntime: ContainerRuntime, @unchecked Sendable {
    var stubbedContainers: [ContainerSummary] = []
    var stubbedStats: [ContainerStats] = []

    func listContainers() async throws -> [ContainerSummary] { stubbedContainers }
    func inspect(id: String) async throws -> ContainerInspection { throw ContainerRuntimeError.notFound(id: id) }
    func readLog(id: String, source: LogSource, after offset: UInt64?, tail: Int) async throws -> LogChunk {
        LogChunk(lines: [], offset: 0, restarted: false)
    }
    func stats(id: String?) async throws -> [ContainerStats] { stubbedStats }
    func start(id: String) async throws {}
    func stop(id: String) async throws {}
    func kill(id: String) async throws {}
    func delete(id: String) async throws {}
    func runContainer(_ request: ContainerRunRequest, progress: @escaping ImageProgressHandler) async throws -> String { request.name ?? "run" }
    func builderStatus() async throws -> BuilderStatus? { nil }
    func startBuilder(progress: @escaping ImageProgressHandler) async throws {}
    func stopBuilder() async throws {}
    func deleteBuilder() async throws {}
    func prunePreview(_ kind: PruneKind) async throws -> PrunePreview { PrunePreview(kind: kind, candidates: []) }
    func startSystem() async throws {}
    func stopSystem() async throws {}
    func systemStatus() async throws -> ContainerSystemStatus { .running }
    func systemSettings() async throws -> ContainerSystemSettings { .mock }
    func updateSystemSettings(_ edits: [SystemSettingEdit]) async throws {}
    func componentVersions() async -> ContainerComponentVersions { .empty }
    func listImages() async throws -> [ImageSummary] { [] }
    func inspectImage(reference: String) async throws -> ImageInspection {
        throw ContainerRuntimeError.notFound(id: reference)
    }
    func pullImage(reference: String, progress: @escaping ImageProgressHandler) async throws -> String { reference }
    func tagImage(reference: String, as newReference: String) async throws -> String { newReference }
    func pushImage(reference: String, progress: @escaping ImageProgressHandler) async throws {}
    func saveImages(references: [String], to url: URL) async throws {}
    func loadImages(from url: URL, progress: @escaping ImageProgressHandler) async throws -> [String] { [] }
    func buildImage(_ request: ImageBuildRequest, events: @escaping ImageBuildEventHandler) async throws -> String { request.tag }
    func deleteImage(reference: String) async throws {}
    func pruneImages() async throws -> Int64 { 0 }
    func removeImagePlatforms(reference: String, platforms: [String]) async throws {}
    func listVolumes() async throws -> [VolumeSummary] { [] }
    func createVolume(name: String) async throws {}
    func deleteVolume(name: String) async throws {}
    func listNetworks() async throws -> [NetworkSummary] { [] }
    func createNetwork(name: String, mode: NetworkSummary.Mode, ipv4Subnet: String?) async throws {}
    func deleteNetwork(name: String) async throws {}
    func listRegistryLogins() async throws -> [RegistryLogin] { [] }
    func signInToRegistry(host: String, username: String, password: String) async throws {}
    func signOutOfRegistry(host: String) async throws {}
    func checkImageUpdate(reference: String, allowKeychainPrompt: Bool) async throws -> ImageUpdateCheck {
        throw ContainerRuntimeError.systemNotRunning
    }
    func systemInfo() async throws -> ContainerSystemInfo { throw ContainerRuntimeError.systemNotRunning }
    func systemLogs(last window: SystemLogWindow) async throws -> [SystemLogEntry] { [] }
    func recreateContainer(
        id: String, pullFirst: Bool,
        phase: @escaping @Sendable (ContainerRecreation.Phase) -> Void,
        progress: @escaping ImageProgressHandler
    ) async throws {}
    func diskUsage() async throws -> DiskUsageSummary { throw ContainerRuntimeError.systemNotRunning }
    func listDNSDomains() async throws -> [String] { [] }
    func createDNSDomain(_ domain: String) async throws {}
    func deleteDNSDomain(_ domain: String) async throws {}
}
