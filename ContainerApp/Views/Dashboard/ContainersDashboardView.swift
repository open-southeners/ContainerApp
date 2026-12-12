import SwiftUI

/// Root dashboard window: `NavigationSplitView` with sidebar + content + toolbar actions.
struct ContainersDashboardView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The prune whose confirmation sheet is showing.
    @State private var pruneKind: PruneKind?

    /// Whether the New Volume sheet is showing.
    @State private var isCreatingVolume = false
    /// Whether the New Network sheet is showing.
    @State private var isCreatingNetwork = false
    /// Whether the Pull Image sheet is showing.
    @State private var isPullingImage = false

    /// What the toolbar's Prune button prunes in the current section; `nil` hides it.
    /// Compose has no prune of its own (projects are removed inside
    /// `ComposeProjectsView`); Settings has its own "Prune Everything".
    private var sectionPruneKind: PruneKind? {
        switch model.sidebarSelection {
        case .images: .danglingImages
        case .volumes: .unusedVolumes
        case .networks: .unusedNetworks
        case .compose, .system: nil
        case .all, .running, .stopped, .none: .stoppedContainers
        }
    }

    private var pruneButtonTitle: String {
        switch sectionPruneKind {
        case .danglingImages: "Prune Images"
        case .unusedVolumes: "Prune Volumes"
        case .unusedNetworks: "Prune Networks"
        default: "Prune"
        }
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
        } detail: {
            ContainerContentView()
        }
        .toolbar {
            // Navigation / leading actions
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                .keyboardShortcut("r", modifiers: .command)
            }

            // Primary / trailing actions
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.openRunSheet()
                } label: {
                    Label("Run Container", systemImage: "play.circle.fill")
                }
                .help("Create a container from an image and start it")
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.systemStatus != .running && model.containerLaunch == nil)

                if model.sidebarSelection == .images {
                    Button {
                        isPullingImage = true
                    } label: {
                        Label("Pull Image", systemImage: "arrow.down.circle")
                    }
                    .disabled(model.systemStatus != .running || model.imageTransfer != nil)

                    Button {
                        model.openBuildSheet()
                    } label: {
                        Label("Build Image", systemImage: "hammer")
                    }
                    .help("Build an image from a Dockerfile")
                    .disabled(model.systemStatus != .running && model.imageBuild == nil)

                    Button {
                        Task { await model.checkImageUpdates() }
                    } label: {
                        Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .help(model.isCheckingImageUpdates
                          ? "Asking the registries…"
                          : "Ask each pulled image's registry whether its tag has a newer image")
                    .disabled(model.systemStatus != .running || model.isCheckingImageUpdates)

                    Button {
                        ImageArchivePanel.load(model: model)
                    } label: {
                        Label("Load Images", systemImage: "square.and.arrow.up.on.square")
                    }
                    .help("Load images from a .tar archive")
                    .disabled(model.systemStatus != .running || model.imageTransfer != nil)
                }

                if model.sidebarSelection == .compose {
                    Button {
                        ComposeProjectPanel.add(model: model)
                    } label: {
                        Label("Add Project", systemImage: "plus")
                    }
                    .help("Add a compose file as a project")
                }

                if model.sidebarSelection == .volumes {
                    Button {
                        isCreatingVolume = true
                    } label: {
                        Label("New Volume", systemImage: "plus")
                    }
                    .disabled(model.systemStatus != .running)
                }

                if model.sidebarSelection == .networks {
                    Button {
                        isCreatingNetwork = true
                    } label: {
                        Label("New Network", systemImage: "plus")
                    }
                    .disabled(model.systemStatus != .running)
                }

                if sectionPruneKind == .danglingImages {
                    // Images offer two prunes, like `container image prune [--all]`.
                    Menu {
                        Button("Dangling Images…") { pruneKind = .danglingImages }
                        Button("All Unused Images…") { pruneKind = .unusedImages }
                    } label: {
                        Label(pruneButtonTitle, systemImage: "trash.slash")
                    }
                } else if let kind = sectionPruneKind {
                    Button {
                        pruneKind = kind
                    } label: {
                        Label(pruneButtonTitle, systemImage: "trash.slash")
                    }
                }
            }
        }
        .fileDropTarget()
        .sheet(item: $pruneKind) { kind in
            PruneSheet(kind: kind)
        }
        .sheet(isPresented: $isCreatingVolume) {
            NewVolumeSheet()
        }
        .sheet(isPresented: $isCreatingNetwork) {
            NewNetworkSheet()
        }
        .sheet(isPresented: $model.isBuildSheetPresented) {
            BuildImageSheet()
        }
        .sheet(isPresented: $model.isRunSheetPresented) {
            RunContainerSheet()
        }
        .sheet(isPresented: $isPullingImage) {
            PullImageSheet()
        }
        .sheet(isPresented: $model.isCommandPalettePresented) {
            CommandPaletteView { isPullingImage = true }
        }
        .sheet(item: $model.containerToRecreate) { container in
            RecreateContainerSheet(
                container: container,
                freshness: model.freshness(of: container),
                canPull: container.imageReference.map(ImageUpdates.isCheckable(reference:)) == true
                    && model.image(withReference: container.imageReference ?? "")?.isBuiltLocally != true
            )
        }
        .task {
            // Initial full refresh (shows isLoading indicator)
            await model.refresh()
            // Poll every 5 s with quiet refreshes; task is cancelled when the window closes.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await model.refresh(quiet: true)
            }
        }
    }
}
