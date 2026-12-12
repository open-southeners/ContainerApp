import AppKit
import SwiftUI

/// The menu bar: File (new things), Edit ▸ Delete, View, and a menu per kind of thing
/// (Container, Image, Compose, System), whose items act on the selection of the page
/// being shown and are greyed out otherwise. Every item opens the dashboard first, since
/// the sheets and confirmations it may show belong to that window.
struct MenuBarCommands: Commands {
    let model: ContainersViewModel
    @Environment(\.openWindow) private var openWindow

    private var isRunning: Bool { model.systemStatus == .running }

    var body: some Commands {
        SidebarCommands()

        // MARK: File

        CommandGroup(replacing: .newItem) {
            Button("Run Container…") { show { model.openRunSheet() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!isRunning && model.containerLaunch == nil)
            Button("Pull Image…") { show { model.isPullSheetPresented = true } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!isRunning || model.imageTransfer != nil)
            Button("Build Image…") { show { model.openBuildSheet() } }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(!isRunning && model.imageBuild == nil)
            Button("Load Images…") { show { ImageArchivePanel.load(model: model) } }
                .disabled(!isRunning || model.imageTransfer != nil)
            Divider()
            Button("New Volume…") { show { model.isNewVolumeSheetPresented = true } }
                .disabled(!isRunning)
            Button("New Network…") { show { model.isNewNetworkSheetPresented = true } }
                .disabled(!isRunning)
            Button("Add Compose Project…") {
                show {
                    model.sidebarSelection = .compose
                    ComposeProjectPanel.add(model: model)
                }
            }
            .keyboardShortcut("o")
        }
        // Nothing to print.
        CommandGroup(replacing: .printItem) {}

        // MARK: Edit

        CommandGroup(after: .pasteboard) {
            Divider()
            Button(model.menuDeleteTitle ?? "Delete") { show { model.deleteMenuSelection() } }
                .disabled(model.menuDeleteTitle == nil)
        }

        // MARK: View

        CommandGroup(before: .sidebar) {
            Button("Refresh") { show { Task { await model.refresh() } } }
                .keyboardShortcut("r")
                .disabled(model.isLoading)
            Divider()
            ForEach(Array(ContainerDetailTab.allCases.enumerated()), id: \.element) { index, tab in
                Button("Container \(tab.displayName)") { show { model.showContainerTab(tab) } }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
            }
            Divider()
        }

        containerMenu
        imageMenu
        composeMenu
        systemMenu
    }

    // MARK: Container

    private var containerMenu: some Commands {
        CommandMenu("Container") {
            let container = model.menuContainer
            let running = container?.state == .running
            Button("Start") { act(container) { c in Task { await model.start(c) } } }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(container == nil || running)
            Button("Stop") { act(container) { c in Task { await model.stop(c) } } }
                .keyboardShortcut(".")
                .disabled(!running)
            Button("Kill") { act(container) { c in Task { await model.kill(c) } } }
                .disabled(!running)
            Button("Recreate…") { act(container) { model.containerToRecreate = $0 } }
                .disabled(container == nil || !isRunning || model.containerRecreation != nil)
            Divider()
            Button("Open Shell") { act(container) { model.openShell($0) } }
                .keyboardShortcut("t", modifiers: [.command, .control])
                .disabled(!running)
            Button("Show Logs") { show { model.showContainerTab(.logs) } }
                .disabled(container == nil)
            Button(container.map { model.isPinned($0) } == true ? "Unpin from Menu Bar" : "Pin to Menu Bar") {
                act(container) { model.togglePin($0) }
            }
            .disabled(container == nil)
        }
    }

    // MARK: Image

    private var imageMenu: some Commands {
        CommandMenu("Image") {
            let image = model.menuImage
            Button("Run…") { act(image) { model.openRunSheet(image: $0.reference) } }
                .disabled(image == nil || !isRunning)
            Button("Pull Update") { act(image) { i in Task { await model.pullUpdate(for: i) } } }
                .disabled(image.map { model.updateOutcome(for: $0) != .updateAvailable } ?? true
                          || model.imageTransfer != nil)
            Button("Check All for Updates") { show { Task { await model.checkImageUpdates() } } }
                .disabled(!isRunning || model.isCheckingImageUpdates)
            Divider()
            Button("Tag…") { act(image) { model.imageToTag = $0 } }
                .disabled(image == nil)
            Button("Push") { act(image) { i in Task { await model.pushImage(i) } } }
                .disabled(image == nil || model.imageTransfer != nil)
            Button("Save…") { act(image) { ImageArchivePanel.save([$0], model: model) } }
                .disabled(image == nil || model.imageTransfer != nil)
            Divider()
            let hasRecipe = image.map { model.buildRecipe(for: $0) != nil } ?? false
            Button("Rebuild") { act(image) { i in Task { await model.rebuild(i) } } }
                .disabled(!hasRecipe || !isRunning || model.imageBuild?.isRunning == true)
            Button("Edit Build…") { act(image) { model.editBuild(of: $0) } }
                .disabled(!hasRecipe)
        }
    }

    // MARK: Compose

    private var composeMenu: some Commands {
        CommandMenu("Compose") {
            let project = model.menuProject
            let usable = project != nil && isRunning
            Button("Up") { act(project) { _ = model.upProject($0) } }
                .disabled(!usable)
            Button("Up and Rebuild") { act(project) { _ = model.upProject($0, rebuild: true, noCache: false) } }
                .disabled(!usable)
            Button("Up and Rebuild Without Cache") { act(project) { _ = model.upProject($0, rebuild: true, noCache: true) } }
                .disabled(!usable)
            Button("Build") { act(project) { _ = model.buildProject($0) } }
                .disabled(!usable)
            Button("Pull") { act(project) { _ = model.pullProject($0) } }
                .disabled(!usable)
            Button("Down") { act(project) { _ = model.downProject($0) } }
                .disabled(!usable)
        }
    }

    // MARK: System

    private var systemMenu: some Commands {
        CommandMenu("System") {
            if isRunning {
                Button("Stop Container System") { show { Task { await model.stopSystem() } } }
                    .disabled(model.isLoading)
                Button("Restart Container System") { show { Task { await model.restartSystem() } } }
                    .disabled(model.isLoading)
            } else {
                Button("Start Container System") { show { Task { await model.startSystem() } } }
                    .disabled(model.isLoading)
            }
            Divider()
            let builderRunning = model.builderStatus?.state == .running
            Button("Start Builder") { show { Task { await model.startBuilder() } } }
                .disabled(!isRunning || builderRunning || model.builderAction != nil || model.imageBuild?.isRunning == true)
            Button("Stop Builder") { show { Task { await model.stopBuilder() } } }
                .disabled(!builderRunning || model.builderAction != nil || model.imageBuild?.isRunning == true)
            Divider()
            Menu("Prune") {
                Button("Stopped Containers…") { prune(.stoppedContainers) }
                Button("Unused Volumes…") { prune(.unusedVolumes) }
                Button("Unused Networks…") { prune(.unusedNetworks) }
                Button("Dangling Images and Other Platforms…") { prune(.danglingImages) }
                Button("All Unused Images…") { prune(.unusedImages) }
                Divider()
                Button("Everything Unused…") { prune(.everything) }
            }
            .disabled(!isRunning)
        }
    }

    // MARK: Helpers

    /// Opens the dashboard, then runs `action`.
    private func show(_ action: @escaping () -> Void) {
        openWindow(id: "containers-window")
        NSApp.activate()
        action()
    }

    /// Runs `action` on `target` when there is one, with the dashboard open.
    private func act<Target>(_ target: Target?, _ action: @escaping (Target) -> Void) {
        guard let target else { return }
        show { action(target) }
    }

    private func prune(_ kind: PruneKind) {
        show { model.pruneRequest = kind }
    }
}
