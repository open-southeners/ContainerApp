import SwiftUI

/// One container in the menu bar popover: a state dot, the name, and its CPU use as a
/// bar and percentage (running containers). On hover the CPU readout gives way to the
/// actions: logs, shell, and stop or start.
struct MenuBarContainerRow: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    let container: ContainerSummary

    @State private var isHovered = false

    private var isRunning: Bool { container.state == .running }

    /// CPU as a share of the container's allocated cores, from the live history.
    private var cpuPercent: Double? {
        model.statsHistory[container.id]?.latest?.cpuPercent
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(container.state.color)
                .frame(width: 7, height: 7)

            Text(container.name)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(container.image)

            if isHovered {
                actions
            } else if isRunning {
                CapsuleBar(fraction: (cpuPercent ?? 0) / 100, color: StatsPalette.cpu)
                    .frame(width: 60)
                Text(StatsFormat.percent(cpuPercent))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)
            } else {
                Text(container.state.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 24)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovered ? Color.primary.opacity(0.06) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            actionButton("Show Logs", systemImage: "doc.text") {
                model.select(container)
                model.detailTab = .logs
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "containers-window")
            }

            actionButton("Open Shell", systemImage: "terminal") {
                model.openShell(container)
            }
            .disabled(!isRunning)

            if isRunning {
                actionButton("Stop Container", systemImage: "stop.circle", tint: .red) {
                    Task { await model.stop(container) }
                }
            } else {
                actionButton("Start Container", systemImage: "play.circle", tint: .green) {
                    Task { await model.start(container) }
                }
            }
        }
    }

    private func actionButton(
        _ title: String,
        systemImage: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}
