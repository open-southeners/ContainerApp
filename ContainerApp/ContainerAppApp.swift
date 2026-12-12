import AppIntents
import SwiftUI

// MARK: - App entry point

@main
struct ContainerAppApp: App {
    @State private var model: ContainersViewModel
    @State private var updater = AppUpdater()
    @State private var setup: ToolchainSetupModel
    /// Compose files, Dockerfiles and folders dropped on the Dock icon, opened from
    /// Finder or sent with its right-click services.
    private let fileReceiver: FileReceiver
    /// Tells the live poll when a window or the popover comes on screen.
    private let surfaceWatcher: SurfaceWatcher

    init() {
        let model: ContainersViewModel
        let surfaceWatcher = SurfaceWatcher()
        self.surfaceWatcher = surfaceWatcher
        #if DEBUG
        // `CONTAINER_APP_DEMO=1` runs a debug build on the mock runtime's canned
        // containers and images, e.g. for screenshots that show no real names.
        let demo = ProcessInfo.processInfo.environment["CONTAINER_APP_DEMO"] == "1"
        #else
        let demo = false
        #endif
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let setup: ToolchainSetupModel
        if demo {
            let mock = MockContainerRuntime()
            model = ContainersViewModel(
                runtime: mock,
                composeRuntime: MockComposeRuntime(containerRuntime: mock),
                composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "ContainerAppDemo") ?? .standard)
            )
            setup = ToolchainSetupModel(installer: MockToolchainInstaller(status: .demo), appVersion: appVersion)
        } else {
            model = ContainersViewModel(
                runtime: ContainerAPIRuntime(),
                composeRuntime: ContainerComposeCLIRuntime(),
                composeStore: ComposeProjectStore()
            )
            setup = ToolchainSetupModel(
                installer: SystemToolchainInstaller(runningContainers: { [weak model] in
                    await model?.runningContainerIDsForSetup() ?? []
                }),
                appVersion: appVersion
            )
        }
        setup.onWillStopSystem = { [weak model] in model?.expectSystemStop() }
        setup.onSystemChanged = { [weak model] in await model?.toolchainChanged() }
        // Keeps the menu bar readout and the stats graphs live with no window open.
        // Not while hosting unit tests, which build their own view models.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            // Set up before launch finishes, so a click on a notice that launched the
            // app still reaches it.
            let notifier = AppNotifier()
            notifier.onStart = { [weak model] id in
                Task { await model?.start(id: id) }
            }
            model.stopNotifier = notifier
            model.completionNotifier = notifier
            model.checksImageUpdatesInBackground = true
            // Demo names stay out of Spotlight.
            model.indexesContainersInSpotlight = !demo
            // With only the menu bar readout on screen, the poll slows down.
            model.isShowingSurface = { SurfaceWatcher.isShowing }
            surfaceWatcher.start { [weak model] in model?.surfacesChanged() }
            model.startLivePolling()
            // Missing tools open the setup window; updates are offered once per app version.
            if !demo {
                Task { await setup.checkAtLaunch() }
            }
        }
        fileReceiver = FileReceiver { [weak model] urls, kinds in
            model?.openFiles(urls, kinds: kinds)
        }
        // For the Shortcuts actions (`@Dependency`).
        AppDependencyManager.shared.add(dependency: model)
        _model = State(initialValue: model)
        _setup = State(initialValue: setup)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContainerView()
                .environment(model)
                .environment(setup)
        } label: {
            MenuBarLabel()
                // Inside the environment, so the opener can read the setup model.
                .modifier(ToolchainSetupOpener())
                .environment(model)
                .environment(setup)
        }
        .menuBarExtraStyle(.window)

        Window("Containers", id: "containers-window") {
            ContainersDashboardView()
                .environment(model)
                .environment(setup)
                // Links from the widgets (container-app://…).
                .onOpenURL { url in
                    NSApp.activate()
                    model.open(url)
                }
        }
        .handlesExternalEvents(matching: [WidgetShared.urlScheme])
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutCommand()
                CheckForUpdatesButton(updater: updater)
                ToolchainSetupButton()
                    .environment(setup)
            }
            CommandGroup(after: .textEditing) {
                Button("Find") { model.requestSearchFocus() }
                    .keyboardShortcut("f")
            }
            MenuBarCommands(model: model)
            GoCommands(model: model)
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
                .environment(setup)
        }
        .windowResizability(.contentMinSize)

        Window("About Container", id: AboutView.windowID) {
            AboutView()
                .environment(model)
                .environment(setup)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultPosition(.center)

        Window("Container Setup", id: ToolchainSetupView.windowID) {
            ToolchainSetupView()
                .environment(setup)
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultPosition(.center)
    }
}
