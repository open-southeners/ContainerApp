import Foundation
import Testing
@testable import ContainerApp

private func container(_ id: String, running: Bool) -> ContainerSummary {
    ContainerSummary(id: id, name: id, image: "alpine:latest", state: running ? .running : .stopped, status: "")
}

@Suite("Pinned container watcher")
struct PinnedChangeWatcherTests {

    @Test("The first poll only sets the baseline")
    func baseline() {
        var watcher = PinnedChangeWatcher()
        #expect(watcher.observe(systemRunning: true, containers: [container("web", running: true)], pinned: ["web"]).isEmpty)
    }

    @Test("A pinned container's start and stop outside the app are reported")
    func reportsOutsideChanges() {
        var watcher = PinnedChangeWatcher()
        _ = watcher.observe(systemRunning: true, containers: [container("web", running: false)], pinned: ["web"])
        #expect(watcher.observe(systemRunning: true, containers: [container("web", running: true)], pinned: ["web"])
            == [PinnedChange(id: "web", started: true)])
        #expect(watcher.observe(systemRunning: true, containers: [], pinned: ["web"])
            == [PinnedChange(id: "web", started: false)])
    }

    @Test("Unpinned containers and changes the app made aren't reported")
    func ignoresOwnAndUnpinned() {
        var watcher = PinnedChangeWatcher()
        let start = Date()
        _ = watcher.observe(systemRunning: true, containers: [container("web", running: false), container("db", running: false)],
                            pinned: ["web"], at: start)
        watcher.expectChange(of: ["web"], at: start)
        #expect(watcher.observe(systemRunning: true, containers: [container("web", running: true), container("db", running: true)],
                                pinned: ["web"], at: start.addingTimeInterval(2)).isEmpty)
        // Long after the app's own start, a stop is someone else's again.
        #expect(watcher.observe(systemRunning: true, containers: [container("web", running: false)],
                                pinned: ["web"], at: start.addingTimeInterval(300))
            == [PinnedChange(id: "web", started: false)])
    }

    @Test("A stopped system starts the comparison over")
    func systemStopResets() {
        var watcher = PinnedChangeWatcher()
        _ = watcher.observe(systemRunning: true, containers: [container("web", running: true)], pinned: ["web"])
        #expect(watcher.observe(systemRunning: false, containers: nil, pinned: ["web"]).isEmpty)
        #expect(watcher.running == nil)
        #expect(watcher.observe(systemRunning: true, containers: [container("web", running: false)], pinned: ["web"]).isEmpty)
    }
}

private final class PinNotifier: StopNotifying {
    var isEnabled = false
    var notifiesPinnedChanges = true
    var posted: [StopNotice] = []
    func post(_ notices: [StopNotice]) { posted += notices }
}

@Suite("Pinned containers through the view model")
@MainActor
struct PinnedContainersViewModelTests {

    private func makeModel(defaults: UserDefaults? = nil) -> (ContainersViewModel, MockContainerRuntime, UserDefaults) {
        let defaults = defaults ?? UserDefaults(suiteName: "PinnedTests-\(UUID())")!
        let runtime = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: runtime,
            composeRuntime: MockComposeRuntime(containerRuntime: runtime),
            composeStore: ComposeProjectStore(defaults: defaults)
        )
        return (model, runtime, defaults)
    }

    @Test("Pins are kept in order and survive a relaunch")
    func persists() async throws {
        let (model, _, defaults) = makeModel()
        await model.refresh()
        let first = try #require(model.containers.first)
        let second = try #require(model.containers.dropFirst().first)
        model.togglePin(second)
        model.togglePin(first)
        #expect(model.pinnedContainers.map(\.id) == [second.id, first.id])

        let (relaunched, _, _) = makeModel(defaults: defaults)
        #expect(relaunched.pinnedContainerIDs == [second.id, first.id])

        model.togglePin(second)
        #expect(model.pinnedContainerIDs == [first.id])
        #expect(!model.isPinned(second))
    }

    @Test("A pinned container started outside the app is notified; one the app starts isn't")
    func notifiesOutsideStart() async throws {
        let (model, runtime, _) = makeModel()
        let notifier = PinNotifier()
        model.stopNotifier = notifier
        await model.pollLive()
        let stopped = model.containers.filter { $0.state != .running }
        try #require(stopped.count >= 2)
        model.togglePin(stopped[0])
        model.togglePin(stopped[1])

        await model.start(stopped[0])
        try await runtime.start(id: stopped[1].id)
        await model.pollLive()
        #expect(notifier.posted.map(\.title) == ["\(stopped[1].id) started"])
        #expect(notifier.posted.first?.containerID == stopped[1].id)
    }

    @Test("A pinned stop isn't told twice when stop notices are on, and nothing is posted when the toggle is off")
    func noDuplicates() async throws {
        let (model, runtime, _) = makeModel()
        let notifier = PinNotifier()
        notifier.isEnabled = true
        model.stopNotifier = notifier
        await model.pollLive()
        let running = try #require(model.runningContainers.first)
        model.togglePin(running)
        try await runtime.stop(id: running.id)
        await model.pollLive()
        await model.stopNoticeTask?.value
        // Only the unexpected-stop notice.
        #expect(notifier.posted.map(\.identifier) == ["stopped-\(running.id)"])

        notifier.posted = []
        notifier.isEnabled = false
        notifier.notifiesPinnedChanges = false
        try await runtime.start(id: running.id)
        await model.pollLive()
        #expect(notifier.posted.isEmpty)
    }
}
