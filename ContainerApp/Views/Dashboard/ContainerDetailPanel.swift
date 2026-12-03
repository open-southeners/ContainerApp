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

                // State badge
                Label(container.state.displayName, systemImage: container.state.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(container.state.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(container.state.color.opacity(0.15), in: Capsule())
                    .overlay(Capsule().strokeBorder(container.state.color.opacity(0.4), lineWidth: 1))
                    .fixedSize()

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
        Button(role: role, action: action) {
            label(title, systemImage: systemImage, iconOnly: iconOnly)
        }
        .buttonStyle(.borderless)
        .help(title)
    }

    /// A header button that shows `tab`; the selected one is highlighted.
    private func viewButton(_ tab: ContainerDetailTab, iconOnly: Bool) -> some View {
        let isSelected = model.detailTab == tab
        return Button {
            model.detailTab = tab
        } label: {
            label(tab.displayName, systemImage: tab.systemImage, iconOnly: iconOnly)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .background(
                    isSelected ? Color.accentColor.opacity(0.15) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(tab.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func label(_ title: String, systemImage: String, iconOnly: Bool) -> some View {
        if iconOnly {
            Label(title, systemImage: systemImage).labelStyle(.iconOnly)
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}
