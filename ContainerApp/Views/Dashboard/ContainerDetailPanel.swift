import SwiftUI

/// Detail panel shown below the container table for the selected container.
/// Header: name, image and state badge on the left; on the right the view buttons
/// (one per `ContainerDetailTab`), then the container actions (Shell, Start/Stop,
/// Kill, Delete). Body: the selected view.
struct ContainerDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    /// Shell/Stop/Kill only make sense for a running container; otherwise the
    /// primary action is Start.
    private var isRunning: Bool {
        container.state == .running
    }

    /// Reloads the inspect details on selection, start/stop and restart (the
    /// container's network addresses change then). Overview and Environment read them.
    private var detailsReloadKey: String {
        "\(container.id)|\(container.state.rawValue)|\(container.startedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// The state, then whether a newer image is waiting.
    private var badges: [StatusBadge] {
        var badges = [StatusBadge(title: container.state.displayName, systemImage: container.state.systemImage, color: container.state.color)]
        switch model.freshness(of: container) {
        case .current:
            break
        case .newerImagePulled:
            badges.append(StatusBadge(
                title: "Newer Image", systemImage: "arrow.triangle.2.circlepath", color: .orange,
                help: "A newer \(container.image) was pulled after this container was created: recreate it to use it"))
        case .updateAvailable:
            badges.append(.updateAvailable(
                help: "The registry has a newer \(container.image): recreate the container to pull and use it"))
        }
        return badges
    }

    var body: some View {
        VStack(spacing: 0) {
            // MARK: Header
            HStack(alignment: .center, spacing: 12) {
                // Name + Image
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.name)
                        .font(.headline)
                    Text(container.image)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                // The name gets its width first; the controls drop to icons before it truncates.
                .layoutPriority(1)

                let pinned = model.isPinned(container)
                Button {
                    model.togglePin(container)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(pinned ? "Unpin from the menu bar" : "Pin to the top of the menu bar, with a notice when it starts or stops outside Container")
                .accessibilityLabel(pinned ? "Unpin" : "Pin")

                BadgeStack(badges: badges)

                Spacer()

                // Full labels when they fit, icons only (with tooltips) when narrow.
                ViewThatFits(in: .horizontal) {
                    trailingControls(iconOnly: false)
                    trailingControls(iconOnly: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // MARK: Selected view
            Group {
                switch model.detailTab {
                case .overview:
                    ContainerOverviewView(container: container)
                case .environment:
                    ContainerEnvironmentView(container: container)
                case .logs:
                    LogsView(container: container)
                case .stats:
                    StatsView(container: container)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: detailsReloadKey) {
            await model.inspect(container)
        }
    }

    /// View buttons, then the container actions (Shell, Start/Stop, Kill, Delete).
    private func trailingControls(iconOnly: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(ContainerDetailTab.allCases, id: \.self) { tab in
                    viewButton(tab, iconOnly: iconOnly)
                }
            }

            Divider()
                .frame(height: 20)

            Group {
                actionButton("Shell", systemImage: "terminal", iconOnly: iconOnly) {
                    model.openShell(container)
                }
                .disabled(!isRunning)

                if isRunning {
                    actionButton("Stop", systemImage: "stop.circle", role: .destructive, iconOnly: iconOnly) {
                        Task { await model.stop(container) }
                    }
                    .tint(.orange)
                } else {
                    actionButton("Start", systemImage: "play.circle", iconOnly: iconOnly) {
                        Task { await model.start(container) }
                    }
                    .tint(.green)
                }

                actionButton("Kill", systemImage: "bolt.circle", role: .destructive, iconOnly: iconOnly) {
                    Task { await model.kill(container) }
                }
                .disabled(!isRunning)

                actionButton("Recreate", systemImage: "arrow.triangle.2.circlepath", iconOnly: iconOnly) {
                    model.containerToRecreate = container
                }
                .disabled(model.systemStatus != .running || model.containerRecreation != nil)

                actionButton("Delete", systemImage: "trash", role: .destructive, iconOnly: iconOnly) {
                    Task { await model.delete(container) }
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func actionButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        iconOnly: Bool,
        action: @escaping () -> Void
    ) -> some View {
        DetailActionButton(title: title, systemImage: systemImage, role: role, iconOnly: iconOnly, action: action)
    }

    /// A header button that shows `tab`; the selected one is highlighted.
    private func viewButton(_ tab: ContainerDetailTab, iconOnly: Bool) -> some View {
        DetailViewButton(
            title: tab.displayName,
            systemImage: tab.systemImage,
            isSelected: model.detailTab == tab,
            iconOnly: iconOnly
        ) {
            model.detailTab = tab
        }
    }
}
