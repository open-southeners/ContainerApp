import SwiftUI
import AppKit

// MARK: - View enum

/// The views of the image detail panel, chosen with buttons in its header.
enum ImageDetailTab: String, CaseIterable, Hashable {
    case overview
    case environment

    var displayName: String {
        switch self {
        case .overview: "Overview"
        case .environment: "Environment"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "info.circle"
        case .environment: "list.bullet.rectangle"
        }
    }
}

// MARK: - Panel

/// Detail panel shown below the image table for the selected image, laid out like
/// the container panel. Header: name, tag and in-use badges on the left; on the right
/// the view buttons (Overview, Environment), then Run, Tag, Push, Save and Delete. Body: the selected view.
struct ImageDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let image: ImageSummary
    /// Asks the images view to show the Tag sheet for this image.
    let onTag: () -> Void
    /// Asks the images view to confirm and delete this image.
    let onDelete: () -> Void

    @State private var selectedTab: ImageDetailTab = .overview

    var body: some View {
        VStack(spacing: 0) {
            // MARK: Header
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(image.displayName)
                        .font(.headline)
                    Text(image.reference)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

                if let tag = image.tag {
                    DetailBadge(title: tag, color: .blue)
                }

                if image.isInUse {
                    DetailBadge(title: "In Use", systemImage: "checkmark.circle.fill", color: .green)
                }

                if model.updateOutcome(for: image) == .updateAvailable {
                    DetailBadge(title: "Update Available", systemImage: "arrow.down.circle.fill", color: .blue)
                        .help("The registry has a newer image for \(image.tag ?? "this tag"): pull it, then recreate the containers that use it")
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

            // MARK: Selected view
            Group {
                switch selectedTab {
                case .overview:
                    ImageOverviewView(image: image)
                case .environment:
                    EnvironmentVariablesView(
                        variables: details?.environment,
                        emptyDescription: "This image sets no environment variables."
                    ) {
                        await model.inspectImage(image)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: image.id) {
            await model.inspectImage(image)
        }
    }

    /// Details only when they belong to this image (selection may be changing).
    private var details: ImageDetails? {
        guard model.selectedImageID == image.id else { return nil }
        return model.imageInspection?.details
    }

    /// View buttons, then the image actions.
    private func trailingControls(iconOnly: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(ImageDetailTab.allCases, id: \.self) { tab in
                    DetailViewButton(
                        title: tab.displayName,
                        systemImage: tab.systemImage,
                        isSelected: selectedTab == tab,
                        iconOnly: iconOnly
                    ) {
                        selectedTab = tab
                    }
                }
            }

            Divider()
                .frame(height: 20)

            DetailActionButton(title: "Run", systemImage: "play.fill", iconOnly: iconOnly) {
                model.openRunSheet(image: image.reference)
            }
            .disabled(model.systemStatus != .running)
            if model.buildRecipe(for: image) != nil {
                DetailActionButton(title: "Rebuild", systemImage: "hammer", iconOnly: iconOnly) {
                    Task { await model.rebuild(image) }
                }
                .disabled(model.systemStatus != .running || model.imageBuild?.isRunning == true)
                .contextMenu {
                    Button("Edit Build…") { model.editBuild(of: image) }
                }
            }
            if model.updateOutcome(for: image) == .updateAvailable {
                DetailActionButton(title: "Pull Update", systemImage: "arrow.down.circle", iconOnly: iconOnly) {
                    Task { await model.pullUpdate(for: image) }
                }
                .disabled(model.imageTransfer != nil)
            }
            DetailActionButton(title: "Tag", systemImage: "tag", iconOnly: iconOnly, action: onTag)
            DetailActionButton(title: "Push", systemImage: "arrow.up.circle", iconOnly: iconOnly) {
                Task { await model.pushImage(image) }
            }
            .disabled(model.imageTransfer != nil)
            DetailActionButton(title: "Save", systemImage: "square.and.arrow.down", iconOnly: iconOnly) {
                ImageArchivePanel.save([image], model: model)
            }
            .disabled(model.imageTransfer != nil)
            DetailActionButton(title: "Delete", systemImage: "trash", role: .destructive, iconOnly: iconOnly, action: onDelete)
        }
        .lineLimit(1)
        .fixedSize()
    }

}

// MARK: - Overview

/// Overview: everything `container image inspect` reports, in sections. The basics
/// (from the image list) show at once; the rest comes from inspect, which the panel
/// loads. Copy JSON copies the same JSON `container image inspect` prints.
private struct ImageOverviewView: View {
    @Environment(ContainersViewModel.self) private var model
    let image: ImageSummary

    @State private var showsLabels = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private var details: ImageDetails? {
        guard model.selectedImageID == image.id else { return nil }
        return model.imageInspection?.details
    }

    /// Names of the containers created from this image.
    private var usedBy: [String] {
        model.containers.filter { $0.imageReference == image.reference }.map(\.name)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            Form {
                generalSection
                if let details {
                    platformsSection(details)
                    configurationSection(details)
                    if !details.labels.isEmpty {
                        labelsSection(details)
                    }
                } else {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading details…").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack {
            Button {
                Task { await model.inspectImage(image) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)

            Button {
                guard let json = model.imageInspection?.json else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(json, forType: .string)
            } label: {
                Label("Copy JSON", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .disabled(details == nil)
            .help("Copy the image's details as JSON, as `container image inspect` prints it")

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: Sections

    private var generalSection: some View {
        Section("General") {
            row("Reference", image.reference, monospaced: true)
            row("Digest", details?.digest ?? image.digestShort, monospaced: true)
            row("Created", image.createdAt.map(Self.dateFormatter.string(from:)) ?? "–")
            row("Size", image.sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .binary) } ?? "–")
            row("Used By", usedBy.isEmpty ? "No containers" : usedBy.joined(separator: "\n"))
            row("Updates", updatesText)
        }
    }

    /// What the registry last said about this image's tag, or why it isn't asked.
    private var updatesText: String {
        if image.isBuiltLocally { return "Built or loaded on this Mac" }
        guard ImageUpdates.isCheckable(image) else { return "Not checked: no registry tag" }
        switch model.updateOutcome(for: image) {
        case .upToDate: return "Up to date"
        case .updateAvailable: return "Newer image in the registry"
        case .unavailable(let reason): return reason
        case nil: return model.isCheckingImageUpdates ? "Checking…" : "Not checked yet"
        }
    }

    private func platformsSection(_ details: ImageDetails) -> some View {
        Section("Platforms") {
            if details.platforms.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(details.platforms) { platform in
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ByteCountFormatter.string(fromByteCount: platform.sizeBytes, countStyle: .binary))
                        Text(platform.digest)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                } label: {
                    Text(platform.name)
                        .font(.system(.body, design: .monospaced))
                }
            }
        }
    }

    private func configurationSection(_ details: ImageDetails) -> some View {
        Section {
            row("Entrypoint", command(details.entrypoint), monospaced: !details.entrypoint.isEmpty)
            row("Command", command(details.command), monospaced: !details.command.isEmpty)
            row("Working Directory", details.workingDirectory ?? "–", monospaced: details.workingDirectory != nil)
            row("User", details.user ?? "Default (root)")
            if let signal = details.stopSignal {
                row("Stop Signal", signal)
            }
            row("Environment Variables", "\(details.environment.count)")
            if let layers = details.layerCount {
                row("Layers", "\(layers)")
            }
            if let author = details.author {
                row("Author", author)
            }
        } header: {
            Text("Configuration")
        } footer: {
            if details.platforms.count > 1, let platform = details.configPlatform {
                Text("As configured for \(platform).").foregroundStyle(.secondary)
            }
        }
    }

    private func labelsSection(_ details: ImageDetails) -> some View {
        Section {
            DisclosureGroup("Labels (\(details.labels.count))", isExpanded: $showsLabels) {
                ForEach(details.labels) { label in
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

    private func row(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    /// Arguments joined with spaces, quoting any that contain a space.
    private func command(_ arguments: [String]) -> String {
        guard !arguments.isEmpty else { return "–" }
        return arguments
            .map { $0.contains(" ") ? "\"\($0)\"" : $0 }
            .joined(separator: " ")
    }
}
