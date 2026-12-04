import SwiftUI

/// Root dashboard window: `NavigationSplitView` with sidebar + content + toolbar actions.
struct ContainersDashboardView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The prune whose confirmation sheet is showing.
    @State private var pruneKind: PruneKind?

    /// Whether the New Volume sheet is showing.
    @State private var isCreatingVolume = false

    /// What the toolbar's Prune button prunes in the current section; `nil` hides it.
    /// Compose has no prune of its own (projects are removed inside
    /// `ComposeProjectsView`); Settings has its own "Prune everything".
    private var sectionPruneKind: PruneKind? {
        switch model.sidebarSelection {
        case .images: .danglingImages
        case .volumes: .unusedVolumes
        case .compose, .settings: nil
        case .all, .running, .stopped, .none: .stoppedContainers
        }
    }

    private var pruneButtonTitle: String {
        switch sectionPruneKind {
        case .danglingImages: "Prune Images"
        case .unusedVolumes: "Prune Volumes"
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

                Button {
                    Task { await model.startSystem() }
                } label: {
                    Label("Start System", systemImage: "play.fill")
                }
                .disabled(model.systemStatus == .running)

                Button {
                    Task { await model.stopSystem() }
                } label: {
                    Label("Stop System", systemImage: "stop.fill")
                }
                .disabled(model.systemStatus != .running)
            }

            // Primary / trailing actions
            ToolbarItemGroup(placement: .primaryAction) {
                // Phase-4 placeholder — always disabled
                Button {
                    // TODO: Phase 4 — implement Run Container
                } label: {
                    Label("Run Container", systemImage: "play.circle.fill")
                }
                .disabled(true)

                if model.sidebarSelection == .volumes {
                    Button {
                        isCreatingVolume = true
                    } label: {
                        Label("New Volume", systemImage: "plus")
                    }
                    .disabled(model.systemStatus != .running)
                }

                if let kind = sectionPruneKind {
                    Button {
                        pruneKind = kind
                    } label: {
                        Label(pruneButtonTitle, systemImage: "trash.slash")
                    }
                }
            }
        }
        .sheet(item: $pruneKind) { kind in
            PruneSheet(kind: kind)
        }
        .sheet(isPresented: $isCreatingVolume) {
            NewVolumeSheet()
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
