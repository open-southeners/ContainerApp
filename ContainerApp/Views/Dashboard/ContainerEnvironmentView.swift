import SwiftUI
import AppKit

/// Environment view: the container's environment variables as a Name/Value table.
/// Read-only for now; its own view so it can become editable later. The details
/// come from `inspect`, which the detail panel loads.
struct ContainerEnvironmentView: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    /// One table row. Identified by position because an environment may repeat a name.
    private struct Variable: Identifiable {
        let id: Int
        let name: String
        let value: String
    }

    @State private var sortOrder: [KeyPathComparator<Variable>] = []

    /// Details only when they belong to this container (selection may be changing).
    private var details: ContainerDetails? {
        guard let inspection = model.inspection,
              model.selectedContainerID == container.id else { return nil }
        return inspection.details
    }

    private var variables: [Variable] {
        let rows = (details?.environment ?? []).enumerated().map { index, entry in
            Variable(id: index, name: entry.key, value: entry.value)
        }
        return sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            if details == nil {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if variables.isEmpty {
                EmptyStateView(
                    title: "No Environment Variables",
                    systemImage: "list.bullet.rectangle",
                    description: "This container's process has no environment variables set."
                )
            } else {
                Table(variables, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.name) { variable in
                        Text(variable.name)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .width(min: 120, ideal: 220)

                    TableColumn("Value", value: \.value) { variable in
                        Text(variable.value)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .help(variable.value)
                    }
                }
            }
        }
    }

    private var toolbar: some View {
        HStack {
            Button {
                Task { await model.inspect(container) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)

            Button {
                let text = (details?.environment ?? [])
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .disabled(details?.environment.isEmpty ?? true)
            .help("Copy the variables as NAME=value lines")

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
