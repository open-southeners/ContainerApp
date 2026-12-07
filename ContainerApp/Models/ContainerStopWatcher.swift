import Foundation

/// What the live poll noticed stopping without the app having asked for it.
enum UnexpectedStop: Equatable, Sendable {
    /// These containers were running and now are stopped or gone (a `--rm`
    /// container is deleted when it exits).
    case containers([String])
    /// The container system stopped while containers were running.
    case system(runningContainers: [String])
}

/// Tells, from one live poll to the next, which running containers stopped
/// unexpectedly.
///
/// The apiserver keeps no exit code or stop time, so "unexpectedly" means: it was
/// running at the last poll, isn't now, and the app didn't stop it (or delete it, or
/// stop the system, or run a Compose command on its project) in the last
/// `expectedWindow` seconds. A stop from a terminal (`container stop`,
/// `container-compose down`) can't be told from a crash and counts too.
struct ContainerStopWatcher: Sendable {
    /// How long after the app starts stopping something a stop still counts as its own.
    static let expectedWindow: TimeInterval = 120
    /// The least time between two notices about the same container, so one that
    /// keeps restarting and dying doesn't flood the screen.
    static let repeatInterval: TimeInterval = 300

    /// Running container ids at the last poll; nil until there is a first poll to
    /// compare with (after launch, or after the system comes back).
    private(set) var running: Set<String>?
    private var expected: [String: Date] = [:]
    private var systemStopExpected: Date?
    private var lastNotice: [String: Date] = [:]

    /// The app is about to stop, kill or delete these containers.
    mutating func expectStop(of ids: some Sequence<String>, at now: Date = Date()) {
        for id in ids { expected[id] = now }
    }

    /// The app is about to stop (or restart) the container system.
    mutating func expectSystemStop(at now: Date = Date()) {
        systemStopExpected = now
    }

    /// Feeds one poll. `containers` is nil when the list couldn't be read, which
    /// changes nothing. Only a system reported as stopped counts as stopped: an
    /// unknown status (a failed ping) keeps the last poll to compare with.
    mutating func observe(
        system: ContainerSystemStatus,
        containers: [ContainerSummary]?,
        at now: Date = Date()
    ) -> UnexpectedStop? {
        expected = expected.filter { now.timeIntervalSince($0.value) < Self.expectedWindow }
        lastNotice = lastNotice.filter { now.timeIntervalSince($0.value) < Self.repeatInterval }

        switch system {
        case .running:
            break
        case .stopped, .unavailable:
            defer { running = nil }
            let wasExpected = systemStopExpected.map { now.timeIntervalSince($0) < Self.expectedWindow } ?? false
            guard let running, !running.isEmpty, !wasExpected else { return nil }
            return .system(runningContainers: running.sorted())
        case .unknown:
            return nil
        }

        guard let containers else { return nil }
        let current = Set(containers.filter { $0.state == .running }.map(\.id))
        defer { running = current }
        guard let previous = running else { return nil }

        let stopped = previous.subtracting(current)
            .filter { expected[$0] == nil && lastNotice[$0] == nil }
            .sorted()
        guard !stopped.isEmpty else { return nil }
        for id in stopped { lastNotice[id] = now }
        return .containers(stopped)
    }
}
