import Foundation
import Testing
@testable import ContainerApp

@Suite("Image summary cache")
struct ImageSummaryCacheTests {

    private func summary(_ reference: String, size: Int64 = 1_000) -> ImageSummary {
        ImageSummary(
            id: reference, reference: reference, displayName: reference, tag: "latest",
            digestShort: "abc", createdAt: nil, sizeBytes: size, architectures: ["arm64"]
        )
    }

    @Test("A row is reused while the digest is the same and it is recent")
    func reuse() {
        let cache = ImageSummaryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        cache.store(summary("alpine"), reference: "alpine", digest: "sha256:a", now: start)

        #expect(cache.summary(reference: "alpine", digest: "sha256:a", now: start.addingTimeInterval(5)) == summary("alpine"))
    }

    @Test("A new digest, an old row or an unknown image is mapped again")
    func misses() {
        let cache = ImageSummaryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        cache.store(summary("alpine"), reference: "alpine", digest: "sha256:a", now: start)

        #expect(cache.summary(reference: "alpine", digest: "sha256:b", now: start) == nil)
        #expect(cache.summary(reference: "nginx", digest: "sha256:a", now: start) == nil)
        let expired = start.addingTimeInterval(ImageSummaryCache.maxAge)
        #expect(cache.summary(reference: "alpine", digest: "sha256:a", now: expired) == nil)
    }

    @Test("Images that are no longer listed are forgotten")
    func pruning() {
        let cache = ImageSummaryCache()
        cache.store(summary("alpine"), reference: "alpine", digest: "sha256:a")
        cache.store(summary("nginx"), reference: "nginx", digest: "sha256:b")

        cache.keep(only: ["nginx"])
        #expect(cache.count == 1)
        #expect(cache.summary(reference: "nginx", digest: "sha256:b") != nil)

        cache.removeAll()
        #expect(cache.count == 0)
    }
}

@Suite("Menu bar image")
@MainActor
struct MenuBarImageTests {

    private func key(cpu: [Double], memory: UInt64 = 512 << 20, count: Int = 3) -> MenuBarLabel.RenderKey {
        MenuBarLabel.RenderKey(
            runningCount: count, cpu: cpu, cpuScale: 100, memoryBytes: memory, diskBytes: nil, scale: 2
        )
    }

    @Test("Numbers that draw the same pixels share a key")
    func samePixels() {
        // 26 pixel rows for 100 %: 0.4 % and 1.1 % both land on row 0.
        #expect(key(cpu: [0.4, 1.1, 0.2]) == key(cpu: [1.1, 0.2, 0.9]))
        // A few bytes more reads as the same "512 MB".
        #expect(key(cpu: [0]) == key(cpu: [0], memory: (512 << 20) + 4_096))
    }

    @Test("A visible change gets a new key")
    func visibleChange() {
        #expect(key(cpu: [0, 0, 0]) != key(cpu: [0, 0, 40]))
        #expect(key(cpu: [0]) != key(cpu: [0], count: 4))
        #expect(key(cpu: [0]) != key(cpu: [0], memory: 900 << 20))
        #expect(key(cpu: [0, 0]) != key(cpu: [0, 0, 0]))
    }

    @Test("Hidden parts don't change the key")
    func hiddenParts() {
        func key(count: Int, cpu: [Double], memory: UInt64, readout: MenuBarReadout) -> MenuBarLabel.RenderKey {
            MenuBarLabel.RenderKey(
                runningCount: count, cpu: cpu, cpuScale: 100, memoryBytes: memory, diskBytes: 1 << 30,
                readout: readout, scale: 2
            )
        }
        let diskOnly: MenuBarReadout = [.disk]
        #expect(key(count: 1, cpu: [0], memory: 1 << 20, readout: diskOnly)
            == key(count: 9, cpu: [80, 90], memory: 900 << 20, readout: diskOnly))
        #expect(key(count: 1, cpu: [0], memory: 1 << 20, readout: .all)
            != key(count: 1, cpu: [0], memory: 1 << 20, readout: diskOnly))
    }

    @Test("Nothing to show draws the plain icon")
    func iconOnly() {
        let none = MenuBarLabel.render(runningCount: 2, cpu: [0, 1], cpuScale: 100, memoryBytes: 1 << 20, readout: [])
        #expect(none === MenuBarLabel.icon)
        // Disk alone before its size is known.
        let noDisk = MenuBarLabel.render(runningCount: 2, cpu: [0, 1], cpuScale: 100, memoryBytes: 1 << 20, readout: [.disk])
        #expect(noDisk === MenuBarLabel.icon)
        #expect(MenuBarReadout.shown(.all, iconOnly: true).isEmpty)
        #expect(MenuBarReadout.shown([.cpu], iconOnly: false) == [.cpu])
    }

    @Test("An unchanged readout returns the image it rendered before")
    func reusesImage() {
        let first = MenuBarLabel.render(runningCount: 2, cpu: [0, 0.3], cpuScale: 100, memoryBytes: 300 << 20)
        let second = MenuBarLabel.render(runningCount: 2, cpu: [0.2, 0], cpuScale: 100, memoryBytes: 300 << 20)
        let third = MenuBarLabel.render(runningCount: 5, cpu: [0.2, 0], cpuScale: 100, memoryBytes: 300 << 20)
        #expect(first === second)
        #expect(first !== third)
    }
}

@Suite("Container list with stats")
struct ContainerListWithStatsTests {

    @Test("A runtime without its own reading gets the list and the stats")
    func defaultReading() async throws {
        let runtime = MockContainerRuntime()
        let reading = try await runtime.listContainersWithStats()
        #expect(reading.containers.map(\.id) == (try await runtime.listContainers()).map(\.id))
        #expect(Set(reading.stats.map(\.id)) == Set(try await runtime.stats(id: nil).map(\.id)))
    }
}

@Suite("Live poll pace")
struct LivePollPaceTests {

    private func stats(rx: UInt64) -> ContainerStats {
        ContainerStats(
            id: "c1", name: nil, cpuPercent: 40, cpuUsageUsec: nil,
            memoryUsageBytes: 100, memoryLimitBytes: 1_000,
            memoryText: nil, networkText: nil, blockIOText: nil,
            networkRxBytes: rx, networkTxBytes: 0,
            blockReadBytes: 0, blockWriteBytes: 0, processCount: 1
        )
    }

    @Test("Polls come five times less often with nothing on screen")
    @MainActor
    func intervals() {
        #expect(LivePollPace(isShowing: true).interval == .seconds(2))
        #expect(LivePollPace(isShowing: false).interval == .seconds(10))
        #expect(ContainersViewModel.livePollInterval == LivePollPace.showing.interval)
    }

    @Test("A sample fills one graph column for every two seconds it covers")
    func columns() {
        #expect(LivePollPace.columns(elapsed: nil) == 1)
        #expect(LivePollPace.columns(elapsed: 0.01) == 1)
        #expect(LivePollPace.columns(elapsed: 2.3) == 1)
        #expect(LivePollPace.columns(elapsed: 4.2) == 2)
        #expect(LivePollPace.columns(elapsed: 10.4) == 5)
        // A long gap (the Mac slept) is not drawn as minutes of the same value.
        #expect(LivePollPace.columns(elapsed: 3_600) == 5)
    }

    @Test("A background sample repeats across its columns with its average rate")
    func containerHistory() {
        var history = ContainerStatsHistory()
        let start = Date(timeIntervalSince1970: 1_000)
        // A container's first sample fills one column however long the poll waited.
        history.record(stats(rx: 0), cpus: 2, at: start, columns: 5)
        #expect(history.samples.count == 1)

        history.record(stats(rx: 10_000), cpus: 2, at: start.addingTimeInterval(10), columns: 5)
        #expect(history.samples.count == 6)
        #expect(history.samples.suffix(5).allSatisfy { $0.networkInRate == 1_000 && $0.cpuPercent == 20 })
        #expect(history.samples.map(\.time.timeIntervalSince1970) == [1_000, 1_002, 1_004, 1_006, 1_008, 1_010])

        // The next sample's rate is measured from the newest one, not from a filled column.
        history.record(stats(rx: 12_000), cpus: 2, at: start.addingTimeInterval(12))
        #expect(history.latest?.networkInRate == 1_000)
        #expect(history.samples.count == 7)
    }

    @Test("The system history fills columns the same way and keeps its capacity")
    func systemHistory() {
        var history = SystemStatsHistory()
        history.record(cpuPercent: 10, memoryBytes: 1, memoryAllocatedBytes: 2, hostMemoryBytes: 3, columns: 5)
        #expect(history.cpuPercents == [10])
        history.record(cpuPercent: 30, memoryBytes: 1, memoryAllocatedBytes: 2, hostMemoryBytes: 3, columns: 5)
        #expect(history.cpuPercents == [10, 30, 30, 30, 30, 30])
        for _ in 0..<20 {
            history.record(cpuPercent: 5, memoryBytes: 1, memoryAllocatedBytes: 2, hostMemoryBytes: 3, columns: 5)
        }
        #expect(history.cpuPercents.count == SystemStatsHistory.capacity)
    }
}
