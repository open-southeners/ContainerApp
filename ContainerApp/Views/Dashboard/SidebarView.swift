import SwiftUI

/// Sidebar: the pages grouped under Containers, Resources and Projects, each with
/// a count, and the container system's status pinned at the bottom.
struct SidebarView: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            ForEach(SidebarGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.sections, id: \.self) { section in
                        Label(section.displayName, systemImage: section.systemImage)
                            // A zero badge is hidden, e.g. while the system is stopped.
                            .badge(model.count(of: section))
                            .tag(section)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Containers")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SystemStatusFooter()
        }
    }
}

/// A small card at the bottom of the sidebar: the container system's state, with a
/// button to start or stop it.
private struct SystemStatusFooter: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(dotColor.opacity(0.25))
                    .frame(width: 16, height: 16)
                Circle()
                    .fill(dotColor)
                    .frame(width: 8, height: 8)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                Text("Container system")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(stateText)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
            }
            .lineLimit(1)

            Spacer(minLength: 4)

            if model.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 24, height: 24)
            } else if let action {
                Button {
                    Task {
                        if model.systemStatus == .running {
                            await model.stopSystem()
                        } else {
                            await model.startSystem()
                        }
                    }
                } label: {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(.quaternary, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(action.title)
                .accessibilityLabel(action.title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Container system \(stateText)")
    }

    private var stateText: String {
        switch model.systemStatus {
        case .running: "Running"
        case .stopped: "Stopped"
        case .unavailable: "Not installed"
        case .unknown: "Checking…"
        }
    }

    private var dotColor: Color {
        switch model.systemStatus {
        case .running: .green
        case .stopped: .gray
        case .unavailable: .orange
        case .unknown: .gray.opacity(0.5)
        }
    }

    /// Stop while running, start while stopped, nothing otherwise.
    private var action: (title: String, systemImage: String)? {
        switch model.systemStatus {
        case .running: ("Stop System", "stop.fill")
        case .stopped: ("Start System", "play.fill")
        default: nil
        }
    }
}
