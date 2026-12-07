import Foundation
import Testing
@testable import ContainerApp

@Suite("Unexpected stop detection")
struct ContainerStopWatcherTests {

    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func containers(running: [String], stopped: [String] = []) -> [ContainerSummary] {
        running.map { ContainerSummary(id: $0, name: $0, image: "alpine", state: .running) }
            + stopped.map { ContainerSummary(id: $0, name: $0, image: "alpine", state: .stopped) }
    }

    @Test("The first poll only sets what to compare with")
    func firstPollIsBaseline() {
        var watcher = ContainerStopWatcher()
        #expect(watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(0)) == nil)
        #expect(watcher.observe(system: .running, containers: containers(running: [], stopped: ["a"]), at: at(2))
            == .containers(["a"]))
    }

    @Test("A running container that stops or disappears is reported once")
    func stopAndRemoval() {
        var watcher = ContainerStopWatcher()
        _ = watcher.observe(system: .running, containers: containers(running: ["a", "b", "c"]), at: at(0))
        // b stopped, c was a --rm container and is gone.
        #expect(watcher.observe(system: .running, containers: containers(running: ["a"], stopped: ["b"]), at: at(2))
            == .containers(["b", "c"]))
        #expect(watcher.observe(system: .running, containers: containers(running: ["a"], stopped: ["b"]), at: at(4)) == nil)
    }

    @Test("Stops the app asked for are not reported, until the window passes")
    func expectedStops() {
        var watcher = ContainerStopWatcher()
        _ = watcher.observe(system: .running, containers: containers(running: ["a", "b"]), at: at(0))
        watcher.expectStop(of: ["a"], at: at(1))
        #expect(watcher.observe(system: .running, containers: containers(running: ["b"], stopped: ["a"]), at: at(2)) == nil)

        // Started again, then dies long after the app's stop.
        _ = watcher.observe(system: .running, containers: containers(running: ["a", "b"]), at: at(200))
        #expect(watcher.observe(system: .running, containers: containers(running: ["b"], stopped: ["a"]), at: at(202))
            == .containers(["a"]))
    }

    @Test("A container that keeps dying is reported at most every few minutes")
    func repeatInterval() {
        var watcher = ContainerStopWatcher()
        _ = watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(0))
        #expect(watcher.observe(system: .running, containers: containers(running: []), at: at(2)) == .containers(["a"]))
        _ = watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(4))
        #expect(watcher.observe(system: .running, containers: containers(running: []), at: at(6)) == nil)
        _ = watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(400))
        #expect(watcher.observe(system: .running, containers: containers(running: []), at: at(402)) == .containers(["a"]))
    }

    @Test("A failed read or unknown status keeps the last poll to compare with")
    func failedPolls() {
        var watcher = ContainerStopWatcher()
        _ = watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(0))
        #expect(watcher.observe(system: .running, containers: nil, at: at(2)) == nil)
        #expect(watcher.observe(system: .unknown("ping failed"), containers: nil, at: at(4)) == nil)
        #expect(watcher.observe(system: .running, containers: containers(running: []), at: at(6)) == .containers(["a"]))
    }

    @Test("The system stopping with containers running is one notice, unless the app stopped it")
    func systemStop() {
        var watcher = ContainerStopWatcher()
        _ = watcher.observe(system: .running, containers: containers(running: ["b", "a"]), at: at(0))
        #expect(watcher.observe(system: .stopped, containers: nil, at: at(2)) == .system(runningContainers: ["a", "b"]))
        // Coming back sets a new baseline instead of reporting anything.
        #expect(watcher.observe(system: .running, containers: containers(running: []), at: at(4)) == nil)

        _ = watcher.observe(system: .running, containers: containers(running: ["a"]), at: at(6))
        watcher.expectSystemStop(at: at(7))
        #expect(watcher.observe(system: .stopped, containers: nil, at: at(8)) == nil)

        // Nothing running: nothing to report.
        var idle = ContainerStopWatcher()
        _ = idle.observe(system: .running, containers: containers(running: []), at: at(0))
        #expect(idle.observe(system: .stopped, containers: nil, at: at(2)) == nil)
    }
}

@Suite("Unexpected stop notices")
struct StopNoticeTests {

    @Test("One or two containers get a notice each, with their last log lines")
    func perContainer() {
        let notices = StopNotice.notices(
            for: .containers(["api", "db"]),
            logTails: ["api": ["listening on :8080", "", "panic: out of memory"]]
        )
        #expect(notices == [
            StopNotice(identifier: "stopped-api", title: "api stopped",
                       body: "listening on :8080\npanic: out of memory", containerID: "api"),
            StopNotice(identifier: "stopped-db", title: "db stopped",
                       body: "It was running and stopped. Open its logs to see why.", containerID: "db"),
        ])
    }

    @Test("Three or more containers, or the system, get one summary")
    func summaries() {
        #expect(StopNotice.notices(for: .containers(["a", "b", "c"])) == [
            StopNotice(identifier: "stopped-several", title: "3 containers stopped", body: "a, b, c", containerID: nil),
        ])
        #expect(StopNotice.notices(for: .system(runningContainers: ["a"])) == [
            StopNotice(identifier: "system-stopped", title: "The container system stopped",
                       body: "1 container was running: a.", containerID: nil),
        ])
    }
}

@MainActor
private final class RecordingNotifier: StopNotifying {
    var isEnabled = true
    var posted: [StopNotice] = []
    func post(_ notices: [StopNotice]) { posted += notices }
}

@Suite("Unexpected stops through the view model")
@MainActor
struct StopNotificationViewModelTests {

    private func makeModel() -> (ContainersViewModel, MockContainerRuntime, RecordingNotifier) {
        let runtime = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: runtime,
            composeRuntime: MockComposeRuntime(containerRuntime: runtime),
            composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "StopNotificationTests-\(UUID())")!)
        )
        let notifier = RecordingNotifier()
        model.stopNotifier = notifier
        return (model, runtime, notifier)
    }

    @Test("A container stopped outside the app is reported; one the app stops isn't")
    func reportsOnlyOutsideStops() async throws {
        let (model, runtime, notifier) = makeModel()
        await model.pollLive()
        let running = model.runningContainers
        try #require(running.count >= 2)

        await model.stop(running[0])
        await model.pollLive()
        await model.stopNoticeTask?.value
        #expect(notifier.posted.isEmpty)

        try await runtime.stop(id: running[1].id)
        await model.pollLive()
        await model.stopNoticeTask?.value
        #expect(notifier.posted.map(\.containerID) == [running[1].id])
        #expect(notifier.posted.first?.body.isEmpty == false)
    }

    @Test("Nothing is posted while the setting is off")
    func respectsSetting() async throws {
        let (model, runtime, notifier) = makeModel()
        notifier.isEnabled = false
        await model.pollLive()
        let id = try #require(model.runningContainers.first?.id)
        try await runtime.stop(id: id)
        await model.pollLive()
        await model.stopNoticeTask?.value
        #expect(notifier.posted.isEmpty)
    }

    @Test("A notification link opens the container on the Logs tab")
    func openLogsLink() throws {
        let (model, _, _) = makeModel()
        model.open(try #require(URL(string: "container-app://container/web?tab=logs")))
        #expect(model.selectedContainerID == "web")
        #expect(model.detailTab == .logs)
        model.open(try #require(URL(string: "container-app://container/web")))
        #expect(model.detailTab == .overview)
    }
}
