import Foundation
import Observation

/// Drives the setup window: checks what's installed, builds a `ToolchainPlan`, and
/// runs it step by step through a `ToolchainInstalling` once the user agrees.
/// Nothing is installed, updated or stopped without the user pressing the button,
/// and a plan that stops the container system also needs `stopConfirmed`.
@MainActor
@Observable
final class ToolchainSetupModel {

    enum Phase: Equatable {
        case idle
        case checking
        /// Checked; `plan` says what would happen.
        case ready
        case running
        case finished
        case failed(String)
    }

    enum StepState: Equatable {
        case pending, running, done, failed
    }

    /// One step of the run in progress or the last run, as the window lists it.
    struct RunStep: Equatable, Identifiable {
        let id: Int
        let step: ToolchainPlan.Step
        var state: StepState
    }

    private(set) var phase: Phase = .idle
    private(set) var status: ToolchainStatus?
    private(set) var plan = ToolchainPlan()
    /// The steps of the run in progress, or of the last one.
    private(set) var runSteps: [RunStep] = []
    /// The running download's progress, 0–1.
    private(set) var downloadProgress: Double?
    /// The output of the commands run so far (Homebrew, `container system start`).
    private(set) var log: [String] = []

    /// Update tools that work but are older than recommended.
    var includeUpdates = true { didSet { rebuildPlan() } }
    /// The user agreed to stop the container system (and its running containers).
    var stopConfirmed = false
    /// Set when a launch check wants the setup window shown; the app opens it.
    var openRequested = false

    /// After anything changed (installed, stopped, started): refresh the app.
    @ObservationIgnored var onSystemChanged: (@MainActor () async -> Void)?
    /// Just before the plan stops the system, so the stop doesn't read as unexpected.
    @ObservationIgnored var onWillStopSystem: (@MainActor () -> Void)?

    @ObservationIgnored private let installer: any ToolchainInstalling
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let appVersion: String

    static let lastCheckedVersionKey = "toolchainCheckedAppVersion"
    static let logLimit = 400

    init(installer: any ToolchainInstalling, defaults: UserDefaults = .standard, appVersion: String) {
        self.installer = installer
        self.defaults = defaults
        self.appVersion = appVersion
    }

    // MARK: Checking

    var isBusy: Bool { phase == .checking || phase == .running }

    /// Detects what's installed and plans what to do.
    func check() async {
        guard !isBusy else { return }
        phase = .checking
        status = await installer.detect()
        stopConfirmed = false
        rebuildPlan()
        phase = .ready
    }

    /// At launch: checks, and asks for the window when something's missing, or once
    /// per app version when updates are recommended.
    func checkAtLaunch() async {
        await check()
        guard let status else { return }
        let lastChecked = defaults.string(forKey: Self.lastCheckedVersionKey)
        if ToolchainSetupTrigger.shouldOpenAtLaunch(status: status, appVersion: appVersion, lastCheckedAppVersion: lastChecked) {
            openRequested = true
        }
        defaults.set(appVersion, forKey: Self.lastCheckedVersionKey)
    }

    private func rebuildPlan() {
        guard let status, phase != .running else { return }
        plan = ToolchainPlanner.plan(for: status, includeUpdates: includeUpdates)
    }

    /// Whether the button that runs the plan is enabled.
    var canRun: Bool {
        guard !plan.isEmpty, !isBusy else { return false }
        return !plan.stopsSystem || stopConfirmed
    }

    // MARK: Running

    /// Runs the plan. Stops at the first failing step; `check()` then plans what's left.
    func run() async {
        guard canRun, let startingStatus = status else { return }
        phase = .running
        log = []
        runSteps = plan.steps.enumerated().map { RunStep(id: $0.offset, step: $0.element, state: .pending) }
        var files: [ToolDownload: URL] = [:]
        var failure: String?
        var changedSystem = false

        steps: for (index, step) in plan.steps.enumerated() {
            runSteps[index].state = .running
            do {
                switch step {
                case .download(let file):
                    downloadProgress = 0
                    files[file] = try await installer.download(file) { [weak self] value in
                        Task { @MainActor in self?.downloadProgress = value }
                    }
                    downloadProgress = nil
                case .stopSystem:
                    guard let cli = startingStatus.container?.url else { throw ToolchainError.containerNotInstalled }
                    onWillStopSystem?()
                    changedSystem = true
                    try await installer.stopSystem(cli: cli)
                case .administratorInstall(let actions):
                    changedSystem = true
                    try await installer.runAdministratorInstall(
                        actions,
                        containerPackage: files[ToolchainRequirements.container.download],
                        composeBinary: files[ToolchainRequirements.compose.download]
                    )
                case .brewInstall(let formulae):
                    changedSystem = true
                    try await installer.brew(["install"] + formulae, output: appender())
                case .brewUpgrade(let formulae):
                    changedSystem = true
                    try await installer.brew(["upgrade"] + formulae, output: appender())
                case .startSystem(let installKernel):
                    // The CLI may have just moved (installed, or replaced by an update).
                    guard let cli = await installer.detect().container?.url else {
                        throw ToolchainError.containerNotInstalled
                    }
                    changedSystem = true
                    try await installer.startSystem(cli: cli, installKernel: installKernel, output: appender())
                }
                runSteps[index].state = .done
            } catch is CancellationError {
                runSteps[index].state = .failed
                failure = "The administrator password prompt was cancelled. Nothing was installed."
                break steps
            } catch {
                runSteps[index].state = .failed
                failure = error.localizedDescription
                break steps
            }
        }
        downloadProgress = nil

        if !files.isEmpty { await installer.removeDownloads() }
        let finalStatus = await installer.detect()
        status = finalStatus
        if changedSystem { await onSystemChanged?() }
        phase = failure.map(Phase.failed) ?? .finished
        stopConfirmed = false
        // What's left, for "Try Again"; `runSteps` keeps how this run went.
        rebuildPlan()
    }

    private func appender() -> @Sendable (String) -> Void {
        { [weak self] chunk in
            Task { @MainActor in self?.appendLog(chunk) }
        }
    }

    private func appendLog(_ chunk: String) {
        let cleaned = String.strippingANSIEscapes(chunk)
        for line in cleaned.split(whereSeparator: \.isNewline) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            log.append(String(line))
        }
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }
}
