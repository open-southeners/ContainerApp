import SwiftUI

/// Confirms a prune after listing what it deletes and the disk space each item holds.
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
                .frame(maxWidth: .infinity, minHeight: 120, maxHeight: 280)

            buttons
        }
        .padding(20)
        .frame(width: 460)
        .task { await load() }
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
            VStack(alignment: .leading, spacing: 8) {
                List(preview.candidates) { candidate in
                    row(candidate)
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))

                HStack(alignment: .firstTextBaseline) {
                    Text(kind == .danglingImages ? "Frees at least" : "Frees about")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(DiskSizeFormat.bytes(preview.totalBytes))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                }
                if let footnote = footnote(for: preview) {
                    Text(footnote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func row(_ candidate: PruneCandidate) -> some View {
        HStack(spacing: 8) {
            Image(systemName: kind == .danglingImages ? "square.stack.3d.up" : "shippingbox")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.name)
                    .lineLimit(1)
                if let detail = candidate.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            Text(candidate.sizeBytes.map(DiskSizeFormat.bytes) ?? "–")
                .monospacedDigit()
                .foregroundStyle(candidate.sizeBytes == nil ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack {
            Spacer()
            if case .ready(let preview) = phase, !preview.isEmpty {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(pruneButtonTitle(preview), role: .destructive) {
                    dismiss()
                    Task { await model.prune(preview) }
                }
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
        case .danglingImages: "Prune dangling images"
        }
    }

    private var explanation: String {
        switch kind {
        case .stoppedContainers:
            "These containers and their disk images are deleted for good. Running containers stay."
        case .danglingImages:
            "Untagged images that no container uses are deleted. Tagged images stay."
        }
    }

    private var emptyMessage: String {
        switch kind {
        case .stoppedContainers: "There are no stopped containers."
        case .danglingImages: "There are no dangling images."
        }
    }

    private func pruneButtonTitle(_ preview: PrunePreview) -> String {
        let count = preview.candidates.count
        switch kind {
        case .stoppedContainers: return count == 1 ? "Delete 1 Container" : "Delete \(count) Containers"
        case .danglingImages: return count == 1 ? "Delete 1 Image" : "Delete \(count) Images"
        }
    }

    private func footnote(for preview: PrunePreview) -> String? {
        switch kind {
        case .danglingImages:
            "Sizes are the downloaded layers. Unpacked copies are freed too, and layers other images share stay."
        case .stoppedContainers where preview.hasUnmeasuredSizes:
            "Some containers couldn't be measured, so the total may be higher."
        case .stoppedContainers:
            nil
        }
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
