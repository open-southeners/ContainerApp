import SwiftUI

/// Confirms a prune after listing what it deletes and the disk space each item holds.
/// When it lists more than one kind of item (always for `.everything`), the list is
/// grouped by category, each with a checkbox to keep it.
struct PruneSheet: View {
    let kind: PruneKind

    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case measuring
        case ready(PrunePreview)
        case failed(String)
    }

    @State private var phase: Phase = .measuring
    /// The categories the user left checked (grouped lists only).
    @State private var included: Set<PruneCategory> = Set(PruneCategory.allCases)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content
                .frame(maxWidth: .infinity, minHeight: 120)

            buttons
        }
        .padding(20)
        .frame(width: 480)
        .task { await load() }
    }

    /// What confirming would delete: the preview, limited to the checked categories.
    private func selection(of preview: PrunePreview) -> PrunePreview {
        isGrouped(preview) ? preview.including(included) : preview
    }

    private func isGrouped(_ preview: PrunePreview) -> Bool {
        kind == .everything || preview.categories.count > 1
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .measuring:
            ProgressView("Measuring disk usage…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let preview) where preview.isEmpty:
            Label(emptyMessage, systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let preview):
            let selected = selection(of: preview)
            VStack(alignment: .leading, spacing: 8) {
                List {
                    if isGrouped(preview) {
                        ForEach(preview.categories, id: \.self) { category in
                            Section {
                                ForEach(preview.candidates(in: category)) { candidate in
                                    row(candidate, isIncluded: selected.candidates.contains(candidate))
                                }
                            } header: {
                                categoryHeader(category, in: preview)
                            }
                        }
                    } else {
                        ForEach(preview.candidates) { candidate in
                            row(candidate, isIncluded: true)
                        }
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                // A List has no height of its own, so in a sheet the footnotes squeeze it
                // to nothing: size it to its rows, scrolling past a cap.
                .frame(minHeight: 110, idealHeight: listHeight(for: preview))

                if kind != .unusedNetworks {
                HStack(alignment: .firstTextBaseline) {
                    Text(selected.categories.contains(.images) ? "Frees at least" : "Frees about")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(DiskSizeFormat.bytes(selected.totalBytes))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                }
                ForEach(footnotes(for: selected), id: \.self) { footnote in
                    Text(footnote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Room for every row (two lines each) and group header, up to a cap.
    private func listHeight(for preview: PrunePreview) -> CGFloat {
        let headers = isGrouped(preview) ? CGFloat(preview.categories.count) * 32 : 0
        return min(CGFloat(preview.candidates.count) * 40 + headers + 8, isGrouped(preview) ? 360 : 260)
    }

    private func categoryHeader(_ category: PruneCategory, in preview: PrunePreview) -> some View {
        let candidates = preview.candidates(in: category)
        let total = candidates.reduce(Int64(0)) { $0 + ($1.sizeBytes ?? 0) }
        return HStack {
            Toggle(isOn: Binding(
                get: { included.contains(category) },
                set: { isOn in
                    withAnimation {
                        if isOn { included.insert(category) } else { included.remove(category) }
                    }
                }
            )) {
                Text("\(kind == .unusedImages && category == .images ? "Unused images" : category.title) (\(candidates.count))")
            }
            .toggleStyle(.checkbox)
            Spacer()
            if category != .networks {
                Text(DiskSizeFormat.bytes(total))
                    .monospacedDigit()
            }
        }
    }

    private func row(_ candidate: PruneCandidate, isIncluded: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: candidate.category.systemImage)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detail = candidate.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            if candidate.category != .networks {
                Text(candidate.sizeBytes.map(DiskSizeFormat.bytes) ?? "–")
                    .monospacedDigit()
                    .foregroundStyle(candidate.sizeBytes == nil ? .secondary : .primary)
            }
        }
        .opacity(isIncluded ? 1 : 0.4)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isIncluded ? "" : "Kept")
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack {
            Spacer()
            if case .ready(let preview) = phase, !preview.isEmpty {
                let selected = selection(of: preview)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(pruneButtonTitle(selected), role: .destructive) {
                    dismiss()
                    Task { await model.prune(selected) }
                }
                .disabled(selected.isEmpty)
            } else {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: Text

    private var title: String {
        switch kind {
        case .stoppedContainers: "Prune stopped containers"
        case .unusedVolumes: "Prune unused volumes"
        case .unusedNetworks: "Prune unused networks"
        case .danglingImages: "Prune dangling images"
        case .unusedImages: "Prune all unused images"
        case .everything: "Prune everything unused"
        }
    }

    private var explanation: String {
        switch kind {
        case .stoppedContainers:
            "These containers and their disk images are deleted for good. Running containers stay."
        case .unusedVolumes:
            "Volumes no container mounts are deleted, with everything stored in them."
        case .unusedNetworks:
            "Networks no container is attached to, running or stopped, are deleted. The built-in default network stays."
        case .danglingImages:
            "Untagged images that no container uses are deleted, along with the unpacked copies of platforms this Mac doesn't run. Tagged images stay."
        case .unusedImages:
            "Every image no container uses, running or stopped, is deleted, tagged or not. You'd have to pull or load them again to use them. Images that stay lose the unpacked copies of platforms this Mac doesn't run."
        case .everything:
            "Stopped containers, the volumes and networks no other container uses, untagged images, and unpacked copies of platforms this Mac doesn't run are deleted. Running containers, what they use, and tagged images stay. Uncheck anything you want to keep."
        }
    }

    private var emptyMessage: String {
        switch kind {
        case .stoppedContainers: "There are no stopped containers."
        case .unusedVolumes: "There are no unused volumes."
        case .unusedNetworks: "There are no unused networks."
        case .danglingImages: "There are no dangling images or other platforms."
        case .unusedImages: "Every image is used by a container."
        case .everything: "There's nothing to prune."
        }
    }

    private func pruneButtonTitle(_ selected: PrunePreview) -> String {
        let count = selected.candidates.count
        switch kind {
        case .stoppedContainers: return count == 1 ? "Delete 1 Container" : "Delete \(count) Containers"
        case .unusedVolumes: return count == 1 ? "Delete 1 Volume" : "Delete \(count) Volumes"
        case .unusedNetworks: return count == 1 ? "Delete 1 Network" : "Delete \(count) Networks"
        case .danglingImages, .unusedImages:
            switch selected.categories {
            case [.images]: return count == 1 ? "Delete 1 Image" : "Delete \(count) Images"
            case [.platforms]: return "Remove Other Platforms"
            default: return count == 1 ? "Delete 1 Item" : "Delete \(count) Items"
            }
        case .everything: return count == 1 ? "Delete 1 Item" : "Delete \(count) Items"
        }
    }

    private func footnotes(for selected: PrunePreview) -> [String] {
        var notes: [String] = []
        if selected.categories.contains(.volumes) {
            notes.append("Data in deleted volumes can't be recovered.")
        }
        if selected.candidates.contains(where: { $0.category != .containers && !$0.requires.isEmpty }) {
            notes.append("Items marked “Used by” go because the stopped containers that use them are deleted too.")
        }
        if kind == .everything, selected.categories.contains(.networks) {
            notes.append("Networks take no disk space; they're removed to tidy up.")
        }
        if selected.categories.contains(.images) {
            notes.append("Image sizes are the downloaded layers. Unpacked copies are freed too, and layers other images share stay.")
        }
        if selected.categories.contains(.platforms) {
            notes.append("Other platforms lose only their unpacked copies; their downloaded layers stay until the image is deleted. A platform is unpacked again if you run it.")
        }
        if selected.hasUnmeasuredSizes {
            notes.append("Some items couldn't be measured, so the total may be higher.")
        }
        return notes
    }

    // MARK: Loading

    private func load() async {
        do {
            phase = .ready(try await model.prunePreview(kind))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
