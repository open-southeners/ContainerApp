import Foundation

/// Where an installed copy of a tool came from, which decides how it's updated.
enum ToolSource: Sendable, Equatable {
    /// A Homebrew formula (`/opt/homebrew`): updated with `brew upgrade`.
    case homebrew
    /// Apple's signed installer package in `/usr/local`.
    case applePackage
    /// `container-compose`'s release binary the app put in `/usr/local/bin`.
    case releaseBinary
    /// Somewhere else (built from source, a custom path): the app leaves it alone.
    case other
}

struct InstalledTool: Sendable, Equatable {
    var url: URL
    var version: String?
    var source: ToolSource
}

/// What's installed right now, as the setup window shows it.
struct ToolchainStatus: Sendable, Equatable {
    /// The `container` CLI the app uses (see `ContainerSystemCLI`'s discovery).
    var container: InstalledTool?
    var compose: InstalledTool?
    /// `brew`, when Homebrew is installed.
    var homebrew: URL?
    var systemRunning = false
    /// Whether a default kernel is installed (`container system start` would prompt).
    var hasKernel = false
    /// Ids of the running containers, which a runtime upgrade stops.
    var runningContainers: [String] = []

    static let empty = ToolchainStatus()

    var containerState: ToolState {
        container.map { ToolchainRequirements.container.state(of: $0.version) } ?? .missing
    }

    var composeState: ToolState {
        compose.map { ToolchainRequirements.compose.state(of: $0.version) } ?? .missing
    }

    /// Something the app can't run properly without.
    var needsSetup: Bool {
        containerState.needsAttention || composeState.needsAttention || (container != nil && !systemRunning && !hasKernel)
    }

    /// Something worth offering, but the app works without it.
    var hasRecommendations: Bool {
        containerState == .outdated || composeState == .outdated
    }
}

// MARK: - Plan

/// The steps that bring the installed tools up to what the app needs, in order.
/// Pure: `ToolchainPlanner.plan(for:)` builds it from a `ToolchainStatus`, and the
/// setup model runs it step by step through a `ToolchainInstalling`.
struct ToolchainPlan: Sendable, Equatable {
    enum Step: Sendable, Equatable, Hashable {
        /// `brew install <formulae>`.
        case brewInstall([String])
        /// `brew upgrade <formulae>`.
        case brewUpgrade([String])
        /// Download and verify a file; nothing is installed yet.
        case download(ToolDownload)
        /// `container system stop`: running containers stop.
        case stopSystem
        /// One administrator prompt: install the downloaded package and binary.
        case administratorInstall(AdministratorActions)
        /// `container system start`, installing the recommended kernel when none is set.
        case startSystem(installKernel: Bool)
    }

    var steps: [Step] = []
    /// Tools that can't be updated from the app (installed some other way), with why.
    var manualNotes: [String] = []

    var isEmpty: Bool { steps.isEmpty }

    /// Whether running the plan stops the container system (and its containers).
    var stopsSystem: Bool { steps.contains(.stopSystem) }

    var needsAdministrator: Bool {
        steps.contains { if case .administratorInstall = $0 { true } else { false } }
    }

    var downloadBytes: Int64 {
        steps.reduce(0) { total, step in
            if case .download(let file) = step { total + file.sizeBytes } else { total }
        }
    }
}

/// What the single administrator step does.
struct AdministratorActions: Sendable, Equatable, Hashable {
    /// Install Apple's `container` package (the verified download).
    var installContainerPackage = false
    /// Put the verified `container-compose` binary in /usr/local/bin.
    var installComposeBinary = false

    var isEmpty: Bool { !installContainerPackage && !installComposeBinary }
}

enum ToolchainPlanner {

    /// What to do. `includeUpdates` adds updates to the recommended versions; without
    /// it only what's missing or below the minimum is installed.
    static func plan(for status: ToolchainStatus, includeUpdates: Bool = true) -> ToolchainPlan {
        var plan = ToolchainPlan()
        let brew = status.homebrew != nil
        var brewInstall: [String] = []
        var brewUpgrade: [String] = []
        var downloads: [ToolDownload] = []
        var admin = AdministratorActions()
        var stop = false

        func wants(_ state: ToolState) -> Bool {
            state.needsAttention || (includeUpdates && state == .outdated)
        }

        // container
        let container = ToolchainRequirements.container
        switch (status.container, status.containerState) {
        case (nil, _):
            if brew {
                brewInstall.append(container.homebrewFormula)
            } else {
                downloads.append(container.download)
                admin.installContainerPackage = true
            }
        case (let tool?, let state) where wants(state):
            switch tool.source {
            case .homebrew:
                brewUpgrade.append(container.homebrewFormula)
                stop = status.systemRunning
            case .applePackage:
                downloads.append(container.download)
                admin.installContainerPackage = true
                stop = status.systemRunning
            case .releaseBinary, .other:
                plan.manualNotes.append(
                    "container \(tool.version ?? "") at \(tool.url.path) wasn't installed by Homebrew or Apple's package, so update it the way you installed it (\(container.recommended) or later)."
                )
            }
        default:
            break
        }

        // container-compose
        let compose = ToolchainRequirements.compose
        switch (status.compose, status.composeState) {
        case (nil, _):
            if brew {
                brewInstall.append(compose.homebrewFormula)
            } else {
                downloads.append(compose.download)
                admin.installComposeBinary = true
            }
        case (let tool?, let state) where wants(state):
            switch tool.source {
            case .homebrew:
                brewUpgrade.append(compose.homebrewFormula)
            case .releaseBinary:
                downloads.append(compose.download)
                admin.installComposeBinary = true
            case .applePackage, .other:
                plan.manualNotes.append(
                    "container-compose \(tool.version ?? "") at \(tool.url.path) wasn't installed by Homebrew or this app, so update it the way you installed it (\(compose.recommended) or later)."
                )
            }
        default:
            break
        }

        // Downloads first: nothing stops until every file is here and verified.
        plan.steps += downloads.map(ToolchainPlan.Step.download)
        if stop { plan.steps.append(.stopSystem) }
        if !admin.isEmpty { plan.steps.append(.administratorInstall(admin)) }
        if !brewInstall.isEmpty { plan.steps.append(.brewInstall(brewInstall)) }
        if !brewUpgrade.isEmpty { plan.steps.append(.brewUpgrade(brewUpgrade)) }

        // Start the system when this plan stopped it or installed `container`, or when
        // it has never started (no kernel yet). A system the user stopped stays stopped.
        let installsContainer = status.container == nil
        let neverStarted = status.container != nil && !status.systemRunning && !status.hasKernel
        if stop || installsContainer || neverStarted {
            plan.steps.append(.startSystem(installKernel: !status.hasKernel))
        }
        return plan
    }
}

// MARK: - When to show the setup window

enum ToolchainSetupTrigger {
    /// Whether to open the setup window at launch. Missing or too-old tools always
    /// open it; updates and recommendations only once per app version (the first
    /// launch after installing or updating the app), so it never nags.
    static func shouldOpenAtLaunch(
        status: ToolchainStatus,
        appVersion: String,
        lastCheckedAppVersion: String?
    ) -> Bool {
        if status.container == nil || status.containerState == .belowMinimum { return true }
        guard appVersion != lastCheckedAppVersion else { return false }
        return status.needsSetup || status.hasRecommendations
    }
}
