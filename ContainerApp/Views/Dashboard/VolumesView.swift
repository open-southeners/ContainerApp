import AppKit
import SwiftUI

/// Volumes section of the dashboard: the volumes table, with the selected volume's
/// details below. Shown inside a `SystemStatusGate`, like Images.
struct VolumesView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The volume pending a delete confirmation.
    @State private var volumeToDelete: VolumeSummary?

    var body: some View {
        @Bindable var model = model
        // GeometryReader for the same VSplitView sizing reason as ImagesView.
        GeometryReader { geometry in
        VSplitView {
            VStack(spacing: 0) {
                if let message = model.errorMessage {
                    ErrorBannerView(message: message) {
                        model.errorMessage = nil
                    }
                }

                PruneSummaryBanner()

                if model.volumes.isEmpty {
                    EmptyStateView(
                        title: "No Volumes",
                        systemImage: "cylinder",
                        description: "Volumes keep data outside a container, so it survives the container being deleted. Create one with New Volume, or with -v name:/path when running a container."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.sortedVolumes.isEmpty {
                    ContentUnavailableView.search(text: model.volumeSearchText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    table
                }
            }

            Group {
                if let selected = model.selectedVolume {
                    VolumeDetailPanel(volume: selected) { volumeToDelete = selected }
                } else {
                    ContentUnavailableView(
                        "No Volume Selected",
                        systemImage: "cylinder.fill",
                        description: Text("Select a volume from the list above to view its details.")
                    )
                }
            }
            .frame(maxWidth: .infinity, minHeight: 200, idealHeight: 240)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .confirmationDialog(
            "Delete \"\(volumeToDelete?.name ?? "")\"?",
            isPresented: Binding(get: { volumeToDelete != nil }, set: { if !$0 { volumeToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let volume = volumeToDelete {
                    Task { await model.deleteVolume(volume) }
                }
                volumeToDelete = nil
            }
            Button("Cancel", role: .cancel) { volumeToDelete = nil }
        } message: {
            Text("The volume and everything stored in it are deleted for good.")
        }
    }

    private var table: some View {
        @Bindable var model = model
        return Table(model.sortedVolumes, selection: $model.selectedVolumeName, sortOrder: $model.volumeSortOrder) {
            TableColumn("Name", value: \.name) { volume in
                HStack(spacing: 6) {
                    Text(volume.name)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if volume.isAnonymous {
                        Text("Anonymous")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            TableColumn("Size", sortUsing: KeyPathComparator(\.sizeSortKey)) { volume in
                Text(volume.sizeBytes.map(DiskSizeFormat.bytes) ?? "–")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 70, ideal: 90)

            TableColumn("Used By", sortUsing: KeyPathComparator(\.inUseSortKey)) { volume in
                Text(usedByText(volume))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            TableColumn("Created", sortUsing: KeyPathComparator(\.createdSortKey)) { volume in
                Text(volume.createdAt?.formatted(.relative(presentation: .named)) ?? "–")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu(forSelectionType: String.self) { names in
            if let name = names.first, let volume = model.volumes.first(where: { $0.name == name }) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: volume.source)])
                }
                Divider()
                Button("Delete…", role: .destructive) { volumeToDelete = volume }
                    .disabled(volume.isInUse)
            }
        } primaryAction: { names in
            model.selectedVolumeName = names.first
        }
    }

    /// Container names, as the table shows them.
    private func usedByText(_ volume: VolumeSummary) -> String {
        guard volume.isInUse else { return "–" }
        return volume.usedBy.map { id in model.containers.first { $0.id == id }?.name ?? id }
            .joined(separator: ", ")
    }
}

// MARK: - Detail panel

/// The selected volume: where it lives, its size and format, the containers that
/// mount it (each a link to the container) and its labels.
struct VolumeDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let volume: VolumeSummary
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(volume.name)
                        .font(.headline)
                        .textSelection(.enabled)
                    Text(volume.isAnonymous ? "Anonymous volume" : "Volume")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

                Spacer()

                HStack(spacing: 12) {
                    DetailActionButton(title: "Show in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: volume.source)])
                    }
                    DetailActionButton(title: "Delete", systemImage: "trash", role: .destructive, action: onDelete)
                        .disabled(volume.isInUse)
                        .help(volume.isInUse ? "Delete the containers that use this volume first" : "Delete")
                }
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                    field("Size", volume.sizeBytes.map(DiskSizeFormat.bytes) ?? "Unknown")
                    field("Format", "\(volume.format) (\(volume.driver) driver)")
                    field("Created", volume.createdAt?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown")
                    field("Disk image", volume.source, monospaced: true)
                    GridRow {
                        Text("Used by").foregroundStyle(.secondary)
                        if volume.usedBy.isEmpty {
                            Text("No container")
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(volume.usedBy, id: \.self) { id in
                                    usedByRow(id)
                                }
                            }
                        }
                    }
                    if !volume.labels.isEmpty {
                        GridRow {
                            Text("Labels").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(volume.labels.sorted(by: { $0.key < $1.key }), id: \.key) { label in
                                    Text(label.value.isEmpty ? label.key : "\(label.key)=\(label.value)")
                                        .font(.system(.body, design: .monospaced))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func field(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func usedByRow(_ id: String) -> some View {
        if let container = model.containers.first(where: { $0.id == id }) {
            HStack(spacing: 6) {
                Button(container.name) { model.showContainer(id: id) }
                    .buttonStyle(.link)
                Label(container.state.displayName, systemImage: container.state.systemImage)
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(container.state.color)
            }
        } else {
            // A container the app hides (a machine or cluster node).
            Text(id).foregroundStyle(.secondary)
        }
    }
}

// MARK: - New volume sheet

/// Asks for a name and creates an empty volume.
struct NewVolumeSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var isCreating = false

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    /// The runtime's own rule for volume names.
    private var isValid: Bool {
        trimmed.count <= 255 && trimmed.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]*/) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Volume")
                .font(.headline)
            TextField("Name", text: $name, prompt: Text("e.g. pgdata"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            Text(trimmed.isEmpty || isValid
                 ? "Mount it with -v \(trimmed.isEmpty ? "name" : trimmed):/path when running a container."
                 : "Use letters, digits, “.”, “_” and “-”, starting with a letter or digit.")
                .font(.caption)
                .foregroundStyle(trimmed.isEmpty || isValid ? Color.secondary : Color.orange)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid || isCreating)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func create() {
        guard isValid, !isCreating else { return }
        isCreating = true
        Task {
            await model.createVolume(named: trimmed)
            dismiss()
        }
    }
}
