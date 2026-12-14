import SwiftUI
import AppKit

/// The Settings window (Container → Settings…, ⌘,), in tabs: General (CLI paths,
/// Docker aliases, the menu bar readout, About), System (the container system's `config.toml`), Storage
/// (disk usage and Prune Everything), DNS (local DNS domains) and Registries (registry
/// logins).
struct SettingsView: View {
    enum Tab: Hashable {
        case general, system, storage, network
    }

    @State private var selection: Tab = .general

    var body: some View {
        TabView(selection: $selection) {
            SwiftUI.Tab("General", systemImage: "gearshape", value: .general) {
                GeneralSettingsTab()
            }
            SwiftUI.Tab("System", systemImage: "cpu", value: .system) {
                SystemSettingsTab()
            }
            SwiftUI.Tab("Storage", systemImage: "internaldrive", value: .storage) {
                StorageSettingsTab()
            }
            SwiftUI.Tab("Network", systemImage: "network", value: .network) {
                NetworkSettingsTab()
            }
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 440, idealHeight: 620)
    }
}

// MARK: - Tabs

/// The app's own settings: where the CLIs are, the Docker aliases and About.
private struct GeneralSettingsTab: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        Form {
            ToolchainSection()

            CLIPathOverrideSection(
                title: "Container CLI",
                placeholder: "/usr/local/bin/container",
                storageKey: "containerCLIPath",
                footer: "Changes take effect on the next refresh."
            )

            CLIPathOverrideSection(
                title: "Container-Compose CLI",
                placeholder: "/opt/homebrew/bin/container-compose",
                storageKey: "containerComposeCLIPath",
                footer: "Install with: brew install container-compose. Changes take effect on the next refresh.",
                onPathChanged: {
                    // Reset the availability probe so the next refresh re-checks the binary.
                    Task { await model.reprobeCompose() }
                }
            )

            DockerCompatSection()

            MenuBarSection()

            NotificationsSection()

            ImageUpdatesSection()

            UpdatesSection()

            LicensesSection()
        }
        .formStyle(.grouped)
    }
}

/// The container system's `config.toml`.
private struct SystemSettingsTab: View {
    var body: some View {
        Form {
            ContainerSystemSettingsSections()
        }
        .formStyle(.grouped)
    }
}

// MARK: - Docker compatibility section

/// Installs/removes shell shims that let `docker` / `docker compose` drive the
/// `container` / `container-compose` CLIs (see `DockerCompatInstaller`).
///
/// The toggle writes a reversible, marker-delimited block into the login
/// shell's rc file; removing it strips the block back out. Status is re-read
/// from disk on appearance and after every action so the button reflects the
/// real file state rather than cached UI state.
private struct DockerCompatSection: View {

    @State private var state = DockerCompatInstaller.InstallState.notInstalled
    @State private var errorMessage: String?

    /// The rc file being edited (`~/.zshrc` or `~/.bash_profile`), shown to the
    /// user so the side effect is never hidden.
    private let rcURL = DockerCompatInstaller.defaultRCURL()

    private var rcDisplayPath: String {
        "~/\(rcURL.lastPathComponent)"
    }

    var body: some View {
        Section {
            HStack {
                if state == .outdated {
                    Button("Update Docker aliases") {
                        perform { try DockerCompatInstaller.update(at: rcURL) }
                    }
                    .buttonStyle(.borderedProminent)
                }
                if state == .notInstalled {
                    Button("Install Docker aliases") {
                        perform { try DockerCompatInstaller.install(at: rcURL) }
                    }
                } else {
                    Button("Remove Docker aliases") {
                        perform { try DockerCompatInstaller.uninstall(at: rcURL) }
                    }
                }
            }

            if let errorMessage {
                Label {
                    Text(errorMessage).foregroundStyle(.orange)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.footnote)
            } else if state == .outdated {
                Label {
                    Text("The aliases in \(rcDisplayPath) are from an older version of Container. Update them to get the latest commands.")
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.footnote)
            } else if state == .current {
                Label {
                    Text("Installed in \(rcDisplayPath). Restart your terminal (or run `source \(rcDisplayPath)`) to use it.")
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                .font(.footnote)
            }
        } header: {
            Text("Docker compatibility")
        } footer: {
            Text("Adds `docker` and `docker compose` shell functions that forward to the container CLIs (e.g. `docker ps` → `container list`). Edits \(rcDisplayPath).")
                .foregroundStyle(.secondary)
        }
        .onAppear { refreshStatus() }
    }

    private func refreshStatus() {
        state = DockerCompatInstaller.installState(at: rcURL)
    }

    private func perform(_ action: () throws -> Void) {
        errorMessage = nil
        do {
            try action()
            refreshStatus()
        } catch {
            errorMessage = "Could not update \(rcDisplayPath): \(error.localizedDescription)"
        }
    }
}

// MARK: - Image updates section

/// Whether images are checked with their registries in the background.
private struct ImageUpdatesSection: View {
    @AppStorage(ContainersViewModel.imageUpdateChecksKey) private var isEnabled = true

    var body: some View {
        Section {
            Toggle("Check images for updates", isOn: $isEnabled)
        } header: {
            Text("Image Updates")
        } footer: {
            Text("""
                Every few hours, asks the registry of each pulled image whether its tag now names a newer \
                image, and marks the images and containers that have one. It only reads the tag's digest, \
                which doesn't count as a pull. Images → Check for Updates asks at any time.
                """)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Menu bar section

/// What the menu bar item shows beside its icon (see `MenuBarReadout`): the icon
/// alone, or any of the running count, CPU graph, memory and disk space.
private struct MenuBarSection: View {
    @AppStorage(MenuBarReadout.storageKey) private var readout = MenuBarReadout.all
    @AppStorage(MenuBarReadout.iconOnlyKey) private var iconOnly = false

    var body: some View {
        Section {
            Picker("Show", selection: $iconOnly) {
                Text("Icon and readout").tag(false)
                Text("Icon only").tag(true)
            }
            Group {
                Toggle("Running containers", isOn: shows(.runningCount))
                Toggle("CPU graph", isOn: shows(.cpu))
                Toggle("Memory in use", isOn: shows(.memory))
                Toggle("Disk space in use", isOn: shows(.disk))
            }
            .disabled(iconOnly)
        } header: {
            Text("Menu Bar")
        } footer: {
            Text("""
                What the menu bar shows beside Container's icon while the container system runs. \
                Turning every part off shows the icon alone. The popover always shows every number.
                """)
                .foregroundStyle(.secondary)
        }
    }

    private func shows(_ part: MenuBarReadout) -> Binding<Bool> {
        Binding(
            get: { readout.contains(part) },
            set: { isOn in
                if isOn { readout.insert(part) } else { readout.remove(part) }
            }
        )
    }
}

// MARK: - Notifications section

/// The toggles for notifications: containers that stop unexpectedly, and long tasks
/// that finish while Container is in the background. Turning one on asks macOS for
/// permission; when that's refused the toggle goes back off and points to System Settings.
private struct NotificationsSection: View {
    @AppStorage(AppNotifier.enabledKey) private var isEnabled = false
    @AppStorage(AppNotifier.completionsEnabledKey) private var notifiesFinishedTasks = true
    @AppStorage(PinnedContainers.notifyKey) private var notifiesPinnedChanges = true
    @State private var isDenied = false

    var body: some View {
        Section {
            Toggle("Notify when a container stops unexpectedly", isOn: authorizing($isEnabled))
            Toggle("Notify when a long task finishes in the background", isOn: authorizing($notifiesFinishedTasks))
            Toggle("Notify when a pinned container starts or stops outside Container", isOn: authorizing($notifiesPinnedChanges))
            if isDenied {
                LabeledContent {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    Label("Notifications are turned off for Container in System Settings.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text("""
                Stops: tells you when a running container stops and Container didn't stop it, with its last \
                log lines. Stops made from a terminal (`container stop`, `container-compose down`) look the \
                same and are reported too. Long tasks: prunes, pulls, pushes, saves, loads, builds and \
                recreates that finish while you're in another app are reported here instead of in the \
                page's banner. Pinned containers: pin one from its panel or right-click menu to list it \
                first in the menu bar and hear when it starts or stops without Container.
                """)
                .foregroundStyle(.secondary)
        }
    }

    /// Asks for permission when `value` is turned on, and leaves it off when refused.
    private func authorizing(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                guard newValue else { value.wrappedValue = false; return }
                Task {
                    let granted = await AppNotifier.requestAuthorization()
                    isDenied = !granted
                    value.wrappedValue = granted
                }
            }
        )
    }
}

// MARK: - Licenses section

/// Opens the bundled `ThirdPartyNotices.txt` (licenses and NOTICE files of the
/// open-source packages linked into the app) in the default text viewer.
/// Sparkle's update settings; only in builds that update themselves.
/// The installed `container` and `container-compose`, with the setup window a click away.
private struct ToolchainSection: View {
    @Environment(ToolchainSetupModel.self) private var setup

    var body: some View {
        Section {
            LabeledContent("container", value: version(setup.status?.container, state: setup.status?.containerState))
            LabeledContent("container-compose", value: version(setup.status?.compose, state: setup.status?.composeState))
            LabeledContent {
                ToolchainSetupButton(title: "Check and Install…")
            } label: {
                Text("Setup")
                Text("Installs what's missing and updates to the versions this release is built for.")
            }
        } header: {
            Text("Container Tools")
        }
        .task {
            if setup.status == nil { await setup.check() }
        }
    }

    private func version(_ tool: InstalledTool?, state: ToolState?) -> String {
        guard setup.status != nil else { return "Checking…" }
        guard let tool else { return "Not installed" }
        let version = tool.version ?? "unknown version"
        switch state {
        case .belowMinimum: return "\(version) (too old)"
        case .outdated: return "\(version) (update available)"
        default: return version
        }
    }
}

private struct UpdatesSection: View {
    @Environment(AppUpdater.self) private var updater

    var body: some View {
        @Bindable var updater = updater
        if updater.isAvailable {
            Section {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
                LabeledContent {
                    CheckForUpdatesButton(updater: updater)
                } label: {
                    Text("Last checked")
                    Text(updater.lastUpdateCheckDate?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Updates are downloaded from the project's GitHub releases and verified before they're installed.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LicensesSection: View {

    private let noticesURL = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")

    var body: some View {
        Section {
            AboutCommand()
            Button("Open Source Licenses") {
                if let noticesURL { NSWorkspace.shared.open(noticesURL) }
            }
            .disabled(noticesURL == nil)
        } header: {
            Text("About")
        } footer: {
            Text("Container is released under the MIT License and includes open-source software from Apple and others under their own licenses.")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Reusable path-override section

/// A `Section` containing a path text field, a Browse… button, and inline
/// validation feedback.  Parameterised so it can be reused for different CLI
/// binaries without copy-pasting.
///
/// `@AppStorage` requires a constant key literal, so the key is passed as a
/// `let` constant and the `AppStorage` wrapper is constructed via the
/// `init(wrappedValue:_:store:)` initialiser inside the view.
private struct CLIPathOverrideSection: View {

    // MARK: Parameters

    let title: String
    let placeholder: String
    let storageKey: String
    let footer: String
    /// Optional closure called when the user commits an edited path — on Return
    /// (`.onSubmit`), when focus leaves the field, or when a Browse… panel
    /// selection is confirmed.  Not called on every character typed, so callers
    /// can perform expensive work (e.g. re-probing a binary) without debouncing.
    /// Inline validation still updates live because it derives from `path` directly.
    var onPathChanged: (() -> Void)? = nil

    // MARK: Local state — backed by @AppStorage via the forwarded binding below

    @State private var path: String = ""
    @FocusState private var isFocused: Bool

    // MARK: Derived validation state

    /// Three mutually exclusive states for the inline validation row.
    private enum ValidationState {
        case empty          // Field is blank → using default discovery
        case found          // Non-empty path and FileManager says it is executable
        case notFound       // Non-empty path but missing / not executable
    }

    private var validationState: ValidationState {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        return FileManager.default.isExecutableFile(atPath: trimmed) ? .found : .notFound
    }

    // MARK: Body

    var body: some View {
        // Sync @State with @AppStorage on appearance and use onChange to propagate edits.
        Section {
            // Path text field
            TextField(placeholder, text: $path)
                .font(.system(.body, design: .monospaced))
                .disableAutocorrection(true)
                .focused($isFocused)
                .onChange(of: path) {
                    // Persist to UserDefaults on every keystroke so inline
                    // validation (validationState) always reflects the current text.
                    UserDefaults.standard.set(path, forKey: storageKey)
                    // NOTE: onPathChanged is NOT called here to avoid a full
                    // reprobeCompose() on every character typed.
                }
                .onSubmit {
                    // Commit on Return key.
                    onPathChanged?()
                }
                .onChange(of: isFocused) {
                    // Commit when focus leaves the field.
                    if !isFocused {
                        onPathChanged?()
                    }
                }

            // Browse… button
            Button("Browse…") { presentOpenPanel() }

            // Inline validation feedback
            validationRow
        } header: {
            Text(title)
        } footer: {
            Text(footer)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            // Bootstrap @State from UserDefaults so the field isn't blank on first render.
            path = UserDefaults.standard.string(forKey: storageKey) ?? ""
        }
    }

    // MARK: Validation row

    @ViewBuilder
    private var validationRow: some View {
        switch validationState {
        case .empty:
            Label {
                Text("Using default discovery (/usr/local/bin, /opt/homebrew/bin, PATH).")
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)

        case .found:
            Label {
                Text("CLI found.")
                    .foregroundStyle(.green)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            .font(.footnote)

        case .notFound:
            Label {
                Text("Not found or not executable — falling back to default discovery.")
                    .foregroundStyle(.orange)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.footnote)
        }
    }

    // MARK: Browse panel

    /// Presents an `NSOpenPanel` restricted to a single executable file and
    /// writes the chosen path back into the local state (which syncs to UserDefaults).
    private func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Select \(title)"
        panel.prompt = "Select"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
        // A panel selection is a committed value; fire the callback immediately.
        onPathChanged?()
    }
}

// MARK: - Preview

#Preview {
    SettingsView()
        .environment(ContainersViewModel(runtime: MockContainerRuntime()))
        .environment(AppUpdater())
        .frame(width: 500, height: 500)
}
