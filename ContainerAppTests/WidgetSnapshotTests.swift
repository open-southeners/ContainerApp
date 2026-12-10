import Foundation
import Testing
@testable import ContainerApp

@Suite("Widget snapshot")
struct WidgetSnapshotTests {

    private func summary(_ id: String, _ state: ContainerState) -> ContainerSummary {
        ContainerSummary(id: id, name: id, image: "alpine:3", state: state)
    }

    private func stats(_ id: String, memory: UInt64) -> ContainerStats {
        ContainerStats(
            id: id, name: nil, cpuPercent: 40, cpuUsageUsec: nil,
            memoryUsageBytes: memory, memoryLimitBytes: 1 << 30,
            memoryText: nil, networkText: nil, blockIOText: nil,
            networkRxBytes: nil, networkTxBytes: nil,
            blockReadBytes: nil, blockWriteBytes: nil, processCount: nil
        )
    }

    @Test("Running containers come first, then the rest, each by name")
    func sorting() {
        let snapshot = WidgetSnapshot.make(
            status: .running,
            containers: [summary("zeta", .running), summary("beta", .stopped),
                         summary("alpha", .running), summary("app10", .exited), summary("app2", .exited)],
            statsHistory: [:],
            systemHistory: SystemStatsHistory()
        )
        #expect(snapshot.containers.map(\.id) == ["alpha", "zeta", "app2", "app10", "beta"])
        #expect(snapshot.running.count == 2)
        #expect(snapshot.notRunning.count == 3)
    }

    @Test("Stats are carried for running containers only")
    func stats() {
        var history = ContainerStatsHistory()
        history.record(stats("web", memory: 24 << 20), cpus: 2, at: Date(timeIntervalSince1970: 0))
        var system = SystemStatsHistory()
        system.record(cpuPercent: 30, memoryBytes: 512 << 20, memoryAllocatedBytes: 1 << 30, hostMemoryBytes: 2 << 30)

        let snapshot = WidgetSnapshot.make(
            status: .running,
            containers: [summary("web", .running)],
            statsHistory: ["web": history],
            systemHistory: system
        )
        let web = try! #require(snapshot.containers.first)
        #expect(web.cpuPercent == 20)
        #expect(web.memoryBytes == 24 << 20)
        #expect(web.cpuHistory == [20])
        #expect(snapshot.cpuPercent == 30)
        #expect(snapshot.memoryFraction == 0.25)
        #expect(snapshot.memoryAllocatedFraction == 0.5)
    }

    @Test("A stopped system shows no containers or numbers")
    func stoppedSystem() {
        var system = SystemStatsHistory()
        system.record(cpuPercent: 30, memoryBytes: 512, memoryAllocatedBytes: 1024, hostMemoryBytes: 2048)
        let snapshot = WidgetSnapshot.make(
            status: .stopped,
            containers: [summary("web", .running)],
            statsHistory: [:],
            systemHistory: system
        )
        #expect(snapshot.system == .stopped)
        #expect(snapshot.containers.isEmpty)
        #expect(snapshot.cpuHistory.isEmpty)
        #expect(snapshot.memoryFraction == 0)
    }

    @Test("Disk usage is carried while the system runs, with its share of the drive")
    func diskUsage() {
        let usage = DiskUsageSummary(
            images: .init(count: 2, active: 1, sizeBytes: 3_000, reclaimableBytes: 0),
            containers: .init(count: 1, active: 1, sizeBytes: 1_000, reclaimableBytes: 0),
            volumes: .init(count: 0, active: 0, sizeBytes: 1_000, reclaimableBytes: 0),
            dataFolder: nil,
            volumeCapacityBytes: 20_000,
            volumeAvailableBytes: 12_000
        )
        let running = WidgetSnapshot.make(
            status: .running, containers: [], statsHistory: [:],
            systemHistory: SystemStatsHistory(), diskUsage: usage
        )
        #expect(running.diskBytes == 5_000)
        #expect(running.diskFraction == 0.25)
        #expect(usage.volumeFraction == 0.25)
        #expect(running.diskUsedBytes == 8_000)
        #expect(running.diskUsedFraction == 0.4)
        #expect(usage.volumeUsedFraction == 0.4)

        let stopped = WidgetSnapshot.make(
            status: .stopped, containers: [], statsHistory: [:],
            systemHistory: SystemStatsHistory(), diskUsage: usage
        )
        #expect(stopped.diskBytes == nil)
        #expect(stopped.diskFraction == nil)
        #expect(stopped.diskUsedFraction == nil)
    }

    @Test("Snapshots written before disk usage still read")
    func olderSnapshot() throws {
        let json = #"{"date":"2027-01-15T08:00:00Z","system":"running","cpuHistory":[],"memoryBytes":1,"memoryLimitBytes":2,"containers":[]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.diskBytes == nil)
        #expect(snapshot.diskUsedFraction == nil)
    }

    @Test("The drive's size and free space are read for a folder that doesn't exist yet")
    func volumeSpace() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "no-such-\(UUID())/deeper")
        let space = try #require(DiskUsageSummary.volumeSpace(at: missing))
        #expect(space.capacity > 0)
        let available = try #require(space.available)
        #expect(available > 0 && available <= space.capacity)
        #expect(DiskUsageSummary.volumeSpace(at: nil) == nil)
    }

    @Test("The reload key changes with states, not with numbers")
    func stateKey() {
        var snapshot = WidgetSnapshot.make(
            status: .running, containers: [summary("web", .running)],
            statsHistory: [:], systemHistory: SystemStatsHistory()
        )
        let key = WidgetBridge.stateKey(snapshot)
        snapshot.containers[0].cpuPercent = 99
        snapshot.memoryBytes = 123
        #expect(WidgetBridge.stateKey(snapshot) == key)
        snapshot.containers[0].state = .stopped
        #expect(WidgetBridge.stateKey(snapshot) != key)
    }

    @Test("Snapshots survive the trip through JSON")
    func codable() throws {
        let snapshot = WidgetSnapshot.make(
            status: .running, containers: [summary("web", .running), summary("db", .stopped)],
            statsHistory: [:], systemHistory: SystemStatsHistory(),
            at: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(WidgetSnapshot.self, from: encoder.encode(snapshot)) == snapshot)
    }

    @Test("Requests older than a minute are dropped")
    func requestAge() {
        let now = Date(timeIntervalSince1970: 1_000)
        let queue = [
            WidgetRequest(kind: .stop, containerID: "web", date: now.addingTimeInterval(-5)),
            WidgetRequest(kind: .start, containerID: "old", date: now.addingTimeInterval(-61)),
            WidgetRequest(kind: .refresh, containerID: nil, date: now.addingTimeInterval(-30)),
        ]
        let fresh = WidgetRequest.unexpired(queue, now: now)
        #expect(fresh.map(\.kind) == [.refresh, .stop])
    }

    @Test("Container links round-trip ids, including ones with dots")
    func containerURL() {
        let url = WidgetShared.containerURL(id: "my.app-1")
        #expect(url.absoluteString == "container-app://container/my.app-1")
        #expect(WidgetShared.dashboardURL().host() == "dashboard")
    }
}

@MainActor
@Suite("Widget links")
struct WidgetLinkTests {

    @Test("A container link selects that container")
    func opensContainer() {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        model.open(WidgetShared.containerURL(id: "postgres"))
        #expect(model.selectedContainerID == "postgres")
        #expect(model.sidebarSelection == .all)
    }

    @Test("Dashboard and foreign links leave the selection alone")
    func ignoresOthers() {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        model.open(WidgetShared.dashboardURL())
        model.open(URL(string: "https://example.com/container/web")!)
        #expect(model.selectedContainerID == nil)
    }
}

@Suite("Disk usage in the live poll")
@MainActor
struct LiveDiskUsageTests {
    @Test("The live poll reads disk usage, then waits a minute before reading it again")
    func pollReadsDiskUsage() async throws {
        let runtime = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: runtime,
            composeRuntime: MockComposeRuntime(containerRuntime: runtime),
            composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "LiveDiskUsage-\(UUID())")!)
        )
        #expect(model.diskUsage == nil)
        await model.pollLive()
        let first = try #require(model.diskUsageTask)
        await first.value
        #expect((model.diskUsage?.totalBytes ?? 0) > 0)

        await model.pollLive()
        #expect(model.diskUsageTask == first)
    }
}

@Suite("Stale widget extension")
struct StaleWidgetExtensionTests {
    private let launch = Date(timeIntervalSince1970: 1_000_000)
    private let appPath = "/Applications/Container.app/Contents/PlugIns/ContainerWidgets.appex/Contents/MacOS/ContainerWidgets"
    private let sparklePath = "/Users/me/Library/Caches/com.opensoutheners.ContainerApp/org.sparkle-project.Sparkle/Installation/x/y/Container.app/Contents/PlugIns/ContainerWidgets.appex/Contents/MacOS/ContainerWidgets"

    @Test func endsOnlyThisUsersExtensionsStartedBeforeLaunch() {
        let processes: [StaleWidgetExtension.Process] = [
            // Left over from the previous version, now in Sparkle's cache.
            .init(pid: 10, uid: 501, path: sparklePath, startTime: 900_000),
            // Started from the current app before it launched.
            .init(pid: 11, uid: 501, path: appPath, startTime: 999_999),
            // Started for this launch.
            .init(pid: 12, uid: 501, path: appPath, startTime: 1_000_001),
            // Another user's.
            .init(pid: 13, uid: 502, path: appPath, startTime: 900_000),
            // Something else.
            .init(pid: 14, uid: 501, path: "/Applications/Container.app/Contents/MacOS/Container", startTime: 900_000),
            .init(pid: 15, uid: 501, path: "/usr/bin/ContainerWidgets", startTime: 900_000),
        ]
        #expect(StaleWidgetExtension.stale(processes, uid: 501, launchDate: launch) == [10, 11])
    }
}
