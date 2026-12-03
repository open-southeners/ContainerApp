import SwiftUI

// MARK: - App entry point

@main
struct ContainerAppApp: App {
    @State private var model: ContainersViewModel

    init() {
        let model = ContainersViewModel(
            runtime: ContainerAPIRuntime(),
            composeRuntime: ContainerComposeCLIRuntime(),
            composeStore: ComposeProjectStore()
        )
        // Keeps the menu bar readout and the stats graphs live with no window open.
        // Not while hosting unit tests, which build their own view models.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            model.startLivePolling()
        }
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
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutCommand() }
            CommandGroup(after: .textEditing) {
                Button("Find") { model.requestSearchFocus() }
                    .keyboardShortcut("f")
            }
        }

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
