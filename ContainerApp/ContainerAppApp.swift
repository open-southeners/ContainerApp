import AppIntents
import SwiftUI

// MARK: - App entry point

@main
struct ContainerAppApp: App {
    @State private var model: ContainersViewModel
    @State private var updater = AppUpdater()
    /// Compose files, Dockerfiles and folders dropped on the Dock icon, opened from
    /// Finder or sent with its right-click services.
    private let fileReceiver: FileReceiver

    init() {
        let model: ContainersViewModel
        #if DEBUG
        // `CONTAINER_APP_DEMO=1` runs a debug build on the mock runtime's canned
        // containers and images, e.g. for screenshots that show no real names.
        let demo = ProcessInfo.processInfo.environment["CONTAINER_APP_DEMO"] == "1"
        #else
        let demo = false
        #endif
        if demo {
            let mock = MockContainerRuntime()
            model = ContainersViewModel(
                runtime: mock,
                composeRuntime: MockComposeRuntime(containerRuntime: mock),
                composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "ContainerAppDemo") ?? .standard)
            )
        } else {
            model = ContainersViewModel(
                runtime: ContainerAPIRuntime(),
                composeRuntime: ContainerComposeCLIRuntime(),
                composeStore: ComposeProjectStore()
            )
        }
        // Keeps the menu bar readout and the stats graphs live with no window open.
        // Not while hosting unit tests, which build their own view models.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            // Set up before launch finishes, so a click on a notice that launched the
            // app still reaches it.
            let notifier = StopNotifier()
            notifier.onStart = { [weak model] id in
                Task { await model?.start(id: id) }
            }
            model.stopNotifier = notifier
            model.startLivePolling()
        }
        fileReceiver = FileReceiver { [weak model] urls, kinds in
            model?.openFiles(urls, kinds: kinds)
        }
        // For the Shortcuts actions (`@Dependency`).
        AppDependencyManager.shared.add(dependency: model)
        _model = State(initialValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContainerView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Window("Containers", id: "containers-window") {
            ContainersDashboardView()
                .environment(model)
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
            }
            CommandGroup(after: .textEditing) {
                Button("Find") { model.requestSearchFocus() }
                    .keyboardShortcut("f")
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .environment(updater)
        }
        .windowResizability(.contentMinSize)

        Window("About Container", id: AboutView.windowID) {
            AboutView()
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultPosition(.center)
    }
}
