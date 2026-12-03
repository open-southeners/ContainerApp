import SwiftUI
import AppKit

/// Environment variables as a sortable Name/Value table, under a toolbar with
/// Refresh and Copy (as `NAME=value` lines). Used for containers and images.
struct EnvironmentVariablesView: View {
    /// nil while the details are loading.
    let variables: [ContainerDetails.KeyValue]?
    /// Shown when there are none, e.g. "This image sets no environment variables."
    let emptyDescription: String
    let refresh: () async -> Void

    /// One table row. Identified by position because an environment may repeat a name.
    private struct Variable: Identifiable {
        let id: Int
        let name: String
        let value: String
    }

    @State private var sortOrder: [KeyPathComparator<Variable>] = []

    private var rows: [Variable] {
        let rows = (variables ?? []).enumerated().map { index, entry in
            Variable(id: index, name: entry.key, value: entry.value)
        }
        return sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            if variables == nil {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                EmptyStateView(
                    title: "No Environment Variables",
                    systemImage: "list.bullet.rectangle",
                    description: emptyDescription
                )
            } else {
                Table(rows, sortOrder: $sortOrder) {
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
                Task { await refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)

            Button {
                let text = (variables ?? [])
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: "\n")
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .disabled(variables?.isEmpty ?? true)
            .help("Copy the variables as NAME=value lines")

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
}
