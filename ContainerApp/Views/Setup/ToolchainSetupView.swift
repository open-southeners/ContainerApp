import AppKit
import SwiftUI

/// The setup window: what the app needs from `container` and `container-compose`,
/// what's installed, and what installing or updating would do; then the run itself.
/// Opens by itself at launch when something's missing (see `ToolchainSetupTrigger`),
/// and from Settings → General, the About window and the "not installed" screen.
struct ToolchainSetupView: View {
    static let windowID = "toolchain-setup"

    @Environment(ToolchainSetupModel.self) private var setup
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    tools
                    switch setup.phase {
                    case .idle, .checking:
                        ProgressView("Checking what's installed…")
                            .frame(maxWidth: .infinity)
                    case .ready:
                        planSection
                    case .running, .finished, .failed:
                        runSection
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 600)
        .frame(minHeight: 460, idealHeight: 560)
        .task {
            if setup.phase == .idle { await setup.check() }
        }
    }

    // MARK: Header

    private var title: String {
        switch setup.phase {
        case .running: return "Installing…"
        case .finished: return "Container is ready"
        case .failed: return "Setup didn't finish"
        default: break
        }
        guard let status = setup.status else { return "Container Setup" }
        if status.needsSetup { return "Set up Container" }
        if !setup.plan.isEmpty { return "Updates for the container tools" }
        return "The container tools are up to date"
    }

    private var subtitle: String {
        switch setup.phase {
        case .finished:
            return setup.status?.systemRunning == true
                ? "The container system is running."
                : "Everything is installed."
        case .failed(let message):
            return message
        default:
            return "Container drives Apple's container runtime and container-compose. This sets them up for you."
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.bold())
                Text(subtitle)
                    .foregroundStyle(setup.phase.isFailure ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }

    // MARK: Tools

    @ViewBuilder
    private var tools: some View {
        if let status = setup.status {
            VStack(alignment: .leading, spacing: 10) {
                ToolRow(
                    name: "container",
                    detail: "Apple's container runtime: runs Linux containers in lightweight VMs.",
                    tool: status.container,
                    state: status.containerState,
                    requirement: ToolchainRequirements.container
                )
                ToolRow(
                    name: "container-compose",
                    detail: "Runs Compose files on the container runtime.",
                    tool: status.compose,
                    state: status.composeState,
                    requirement: ToolchainRequirements.compose
                )
                if status.container != nil {
                    Label(status.systemRunning ? "The container system is running." : "The container system is stopped.",
                          systemImage: status.systemRunning ? "power.circle.fill" : "power.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Plan

    @ViewBuilder
    private var planSection: some View {
        @Bindable var setup = setup
        if let status = setup.status {
            if status.containerState == .outdated || status.composeState == .outdated {
                Toggle("Update to the versions this release of Container is built for", isOn: $setup.includeUpdates)
            }
        }

        if !setup.plan.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("What happens").font(.headline)
                ForEach(Array(setup.plan.steps.enumerated()), id: \.offset) { _, step in
                    Label(step.title, systemImage: step.symbol)
                }
                if setup.plan.downloadBytes > 0 {
                    Text("Downloads \(ByteCountFormatter.string(fromByteCount: setup.plan.downloadBytes, countStyle: .file)) from GitHub. Each file is checked against the SHA-256 this release of Container expects, and Apple's package must carry Apple's notarized signature, before anything is installed.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if setup.plan.needsAdministrator {
                    Text("macOS asks for an administrator password once, to install into /usr/local.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }

        if setup.plan.stopsSystem {
            stopWarning
        }

        ForEach(setup.plan.manualNotes, id: \.self) { note in
            Label(note, systemImage: "info.circle")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var stopWarning: some View {
        @Bindable var setup = setup
        let running = setup.status?.runningContainers ?? []
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text("Updating container stops the container system.")
                    .font(.headline)
                if running.isEmpty {
                    Text("No containers are running.")
                } else {
                    Text("\(running.count) running \(running.count == 1 ? "container stops" : "containers stop") and \(running.count == 1 ? "isn't" : "aren't") started again: \(running.joined(separator: ", ")).")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Stop the container system to update", isOn: $setup.stopConfirmed)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    // MARK: Run

    private var runSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(setup.runSteps) { item in
                HStack(spacing: 8) {
                    stateIcon(item.state).frame(width: 18)
                    Text(item.step.title)
                    if item.state == .running, case .download = item.step, let progress = setup.downloadProgress {
                        ProgressView(value: progress).frame(width: 120)
                    }
                }
            }
            if !setup.log.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(setup.log.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .id("log-end")
                    }
                    .frame(height: 150)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: setup.log.count) { proxy.scrollTo("log-end", anchor: .bottom) }
                }
            }
        }
    }

    @ViewBuilder
    private func stateIcon(_ state: ToolchainSetupModel.StepState) -> some View {
        switch state {
        case .pending: Image(systemName: "circle").foregroundStyle(.tertiary)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if setup.phase == .ready || setup.phase == .finished || setup.phase.isFailure {
                Button("Check Again") { Task { await setup.check() } }
            }
            Spacer()
            switch setup.phase {
            case .ready:
                Button(setup.plan.isEmpty ? "Close" : "Not Now") { dismissWindow() }
                    .keyboardShortcut(.cancelAction)
                if !setup.plan.isEmpty {
                    Button(primaryTitle) { Task { await setup.run() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!setup.canRun)
                }
            case .failed:
                Button("Close") { dismissWindow() }
                    .keyboardShortcut(.cancelAction)
                Button("Try Again") { Task { await setup.check() } }
                    .keyboardShortcut(.defaultAction)
            case .finished:
                Button("Done") { dismissWindow() }
                    .keyboardShortcut(.defaultAction)
            case .idle, .checking, .running:
                Button("Close") { dismissWindow() }
                    .disabled(setup.phase == .running)
            }
        }
        .padding(16)
    }

    private var primaryTitle: String {
        setup.status?.container == nil || setup.status?.compose == nil ? "Install" : "Update"
    }
}

// MARK: - Tool row

private struct ToolRow: View {
    let name: String
    let detail: String
    let tool: InstalledTool?
    let state: ToolState
    let requirement: ToolRequirement

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).font(.body.monospaced().bold())
                    if let tool {
                        Text(tool.version ?? "unknown version").foregroundStyle(.secondary)
                    }
                }
                Text(stateText).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(detail)
    }

    private var stateText: String {
        switch state {
        case .missing: "Not installed. \(detail)"
        case .belowMinimum: "Too old: Container needs \(requirement.minimum) or later."
        case .outdated: "Works, but this release of Container is built for \(requirement.recommended)."
        case .current: "Up to date."
        case .unknownVersion: "Installed, but its version couldn't be read."
        }
    }

    @ViewBuilder
    private var badge: some View {
        switch state {
        case .current: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .outdated, .unknownVersion: Image(systemName: "arrow.up.circle.fill").foregroundStyle(.orange)
        case .missing, .belowMinimum: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }
}

// MARK: - Labels

extension ToolchainPlan.Step {
    var title: String {
        switch self {
        case .download(let file):
            "Download \(file.url.lastPathComponent) and check it"
        case .stopSystem:
            "Stop the container system"
        case .administratorInstall(let actions):
            [
                actions.installContainerPackage ? "install Apple's container package" : nil,
                actions.installComposeBinary ? "install container-compose in /usr/local/bin" : nil,
            ]
            .compactMap { $0 }
            .joined(separator: ", ")
            .capitalizedFirst
        case .brewInstall(let formulae):
            "brew install \(formulae.joined(separator: " "))"
        case .brewUpgrade(let formulae):
            "brew upgrade \(formulae.joined(separator: " "))"
        case .startSystem(let installKernel):
            installKernel
                ? "Install the recommended Linux kernel and start the container system"
                : "Start the container system"
        }
    }

    var symbol: String {
        switch self {
        case .download: "arrow.down.circle"
        case .stopSystem: "stop.circle"
        case .administratorInstall: "lock.shield"
        case .brewInstall, .brewUpgrade: "mug"
        case .startSystem: "power.circle"
        }
    }
}

extension ToolchainSetupModel.Phase {
    var isFailure: Bool {
        if case .failed = self { true } else { false }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Opening

/// Opens the setup window when a launch check asks for it. Attached to the menu bar
/// label, the one view that exists from launch on.
struct ToolchainSetupOpener: ViewModifier {
    @Environment(ToolchainSetupModel.self) private var setup
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: setup.openRequested, initial: true) { _, requested in
            guard requested else { return }
            setup.openRequested = false
            openWindow(id: ToolchainSetupView.windowID)
            NSApp.activate()
        }
    }
}

/// "Container Tools…": opens the setup window and checks again.
struct ToolchainSetupButton: View {
    var title = "Container Tools…"
    @Environment(ToolchainSetupModel.self) private var setup
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            openWindow(id: ToolchainSetupView.windowID)
            NSApp.activate()
            Task { await setup.check() }
        }
        .disabled(setup.isBusy)
    }
}
