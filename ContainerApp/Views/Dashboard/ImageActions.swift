import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Pull sheet

/// Asks for an image reference and pulls it; progress shows on the Images page.
struct PullImageSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var reference = ""

    private var trimmed: String { reference.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { ImageReferenceInput.isPlausible(trimmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pull Image")
                .font(.headline)
            TextField("Image", text: $reference, prompt: Text("e.g. nginx:latest"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(pull)
                .imageReferenceSuggestions(text: $reference, local: localImages)
            Text(trimmed.isEmpty || isValid
                 ? "A name on Docker Hub, or a full reference such as ghcr.io/owner/app:1.0. Without a tag, latest is pulled."
                 : "An image reference has no spaces and doesn't start with “-”.")
                .font(.caption)
                .foregroundStyle(trimmed.isEmpty || isValid ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Pull", action: pull)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid || model.imageTransfer != nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    /// Images on this Mac, to pull again for a newer version.
    private var localImages: [String] {
        Array(Set(model.images.map { ContainersViewModel.shortReference($0.reference) })).sorted()
    }

    private func pull() {
        guard isValid, model.imageTransfer == nil else { return }
        let reference = trimmed
        dismiss()
        Task { await model.pullImage(reference: reference) }
    }
}

// MARK: - Tag sheet

/// Asks for a new name for an image.
struct TagImageSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let image: ImageSummary
    @State private var reference = ""

    private var trimmed: String { reference.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { ImageReferenceInput.isPlausible(trimmed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tag \(ContainersViewModel.shortReference(image.reference))")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            TextField("New name", text: $reference, prompt: Text("e.g. registry.local/app:1.0"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(tag)
            Text(trimmed.isEmpty || isValid
                 ? "The image gets a second name; the current one stays. Push it under the new name to copy it to that registry."
                 : "An image reference has no spaces and doesn't start with “-”.")
                .font(.caption)
                .foregroundStyle(trimmed.isEmpty || isValid ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Tag", action: tag)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { reference = ContainersViewModel.shortReference(image.reference) }
    }

    private func tag() {
        guard isValid else { return }
        let reference = trimmed
        dismiss()
        Task { await model.tagImage(image, as: reference) }
    }
}

// MARK: - Progress banner

/// The running pull, push, save or load: its step and a progress bar.
struct ImageTransferBanner: View {
    @Environment(ContainersViewModel.self) private var model

    var body: some View {
        if let transfer = model.imageTransfer {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(transfer.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text([transfer.progress.step, transfer.progress.detail].compactMap(\.self).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if let fraction = transfer.progress.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Archive panels

/// Save and open panels for image archives (`.tar`, as `container image save` writes).
@MainActor
enum ImageArchivePanel {
    /// Asks where to save `images`, then saves them.
    static func save(_ images: [ImageSummary], model: ContainersViewModel) {
        guard !images.isEmpty else { return }
        let panel = NSSavePanel()
        panel.title = "Save Image"
        panel.prompt = "Save"
        panel.allowedContentTypes = [.imageArchive]
        panel.nameFieldStringValue = suggestedName(for: images)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.saveImages(images, to: url) }
    }

    /// Asks for an archive, then loads every image in it.
    static func load(model: ContainersViewModel) {
        let panel = NSOpenPanel()
        panel.title = "Load Images"
        panel.prompt = "Load"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.imageArchive]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.loadImages(from: url) }
    }

    /// `nginx_latest.tar` for one image, `images.tar` for several.
    nonisolated static func suggestedName(for images: [ImageSummary]) -> String {
        guard images.count == 1 else { return "images.tar" }
        let short = ContainersViewModel.shortReference(images[0].reference)
        let safe = short.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
        return String(safe) + ".tar"
    }
}

extension UTType {
    /// `public.tar-archive`, the type of `container image save` output.
    static let imageArchive: UTType = UTType("public.tar-archive") ?? UTType(filenameExtension: "tar") ?? .data
}
