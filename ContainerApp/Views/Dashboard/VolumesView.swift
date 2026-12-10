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

/// The selected volume, laid out like the image and container panels. Header: name
/// and an In Use badge on the left, Show in Finder and Delete on the right. Body:
/// grouped sections with the volume's details, the containers that mount it (each a
/// link to the container) and its labels.
struct VolumeDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let volume: VolumeSummary
    let onDelete: () -> Void

    @State private var showsLabels = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            // MARK: Header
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

                if volume.isInUse {
                    DetailBadge(title: "In Use", systemImage: "checkmark.circle.fill", color: .green)
                }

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

            // MARK: Overview
            Form {
                generalSection
                usedBySection
                if !volume.labels.isEmpty {
                    labelsSection
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sourceURL: URL { URL(filePath: volume.source) }

    private func trailingControls(iconOnly: Bool) -> some View {
        HStack(spacing: 12) {
            DetailActionButton(title: "Show in Finder", systemImage: "folder", iconOnly: iconOnly) {
                NSWorkspace.shared.activateFileViewerSelecting([sourceURL])
            }
            DetailActionButton(title: "Delete", systemImage: "trash", role: .destructive, iconOnly: iconOnly, action: onDelete)
                .disabled(volume.isInUse)
                .help(volume.isInUse ? "Delete the containers that use this volume first" : "Delete")
        }
        .lineLimit(1)
        .fixedSize()
    }

    // MARK: Sections

    private var generalSection: some View {
        Section("General") {
            LabeledContent("Name") {
                ActionValueButton.copy(volume.name, monospaced: true, what: "the volume name")
            }
            row("Size", volume.sizeBytes.map(DiskSizeFormat.bytes) ?? "–")
            row("Created", volume.createdAt.map(Self.dateFormatter.string(from:)) ?? "–")
            row("Format", volume.format)
            row("Driver", volume.driver)
            LabeledContent("Disk Image") {
                ActionValueButton.showInFinder(volume.source, url: sourceURL)
            }
        }
    }

    private var usedBySection: some View {
        Section("Used By") {
            if volume.usedBy.isEmpty {
                Text("No containers").foregroundStyle(.secondary)
            }
            ForEach(volume.usedBy, id: \.self) { id in
                usedByRow(id)
            }
        }
    }

    private var labelsSection: some View {
        Section {
            DisclosureGroup("Labels (\(volume.labels.count))", isExpanded: $showsLabels) {
                ForEach(volume.labels.sorted(by: { $0.key < $1.key }), id: \.key) { label in
                    LabeledContent {
                        Text(label.value)
                            .font(.system(.body, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    } label: {
                        Text(label.key)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    // MARK: Helpers

    /// A container that mounts the volume, linking to it, with its state.
    @ViewBuilder
    private func usedByRow(_ id: String) -> some View {
        if let container = model.containers.first(where: { $0.id == id }) {
            LabeledContent {
                ActionValueButton(text: container.name, systemImage: "arrow.right.circle", help: "Show this container") {
                    model.showContainer(id: id)
                }
            } label: {
                Label(container.state.displayName, systemImage: container.state.systemImage)
                    .foregroundStyle(container.state.color)
            }
        } else {
            // A container the app hides (a machine or cluster node).
            LabeledContent("Hidden container") {
                Text(id)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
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
