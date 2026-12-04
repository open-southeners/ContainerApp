import AppKit
import SwiftUI

/// Settings → Storage: the disk space images, containers and volumes take
/// (`container system df`), how much of it pruning would free, and Prune Everything.
struct StorageSettingsTab: View {
    @Environment(ContainersViewModel.self) private var model
    @State private var isPruning = false

    var body: some View {
        Form {
            usageSection
            pruneSection
        }
        .formStyle(.grouped)
        .task(id: model.systemStatus) {
            await model.loadDiskUsage()
        }
        // A prune elsewhere (or here) changes the numbers.
        .onChange(of: model.pruneSummary) {
            Task { await model.loadDiskUsage() }
        }
        .sheet(isPresented: $isPruning) {
            PruneSheet(kind: .everything)
        }
    }

    // MARK: Usage

    @ViewBuilder
    private var usageSection: some View {
        Section {
            if let usage = model.diskUsage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(DiskSizeFormat.bytes(usage.totalBytes))
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                        Text("used")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(DiskSizeFormat.bytes(usage.reclaimableBytes)) reclaimable")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    UsageBar(usage: usage)
                }
                .padding(.vertical, 4)

                ForEach(Kind.allCases, id: \.self) { kind in
                    UsageRow(kind: kind, usage: kind.usage(in: usage))
                }

                if let folder = usage.dataFolder {
                    LabeledContent("Data folder") {
                        HStack(spacing: 8) {
                            Text(displayPath(folder))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([folder])
                            }
                        }
                    }
                }
            } else if let error = model.diskUsageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if model.systemStatus == .running {
                ProgressView().controlSize(.small)
            } else {
                Text("Start the container system to see its disk usage.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("Disk Usage")
                Spacer()
                Button {
                    Task { await model.loadDiskUsage() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Measure again")
                .disabled(model.systemStatus != .running)
            }
        } footer: {
            Text("Reclaimable space is what stopped containers, unused volumes and images no container uses hold.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Prune

    private var pruneSection: some View {
        Section {
            HStack {
                Text("Free up disk space")
                Spacer()
                Button("Prune Everything…") { isPruning = true }
                    .disabled(model.systemStatus != .running)
            }
            if let summary = model.pruneSummary {
                Label {
                    Text(summary)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                .font(.footnote)
            }
        } header: {
            Text("Prune")
        } footer: {
            Text(model.systemStatus == .running
                 ? "Deletes stopped containers, the volumes and networks no remaining container uses, and untagged images, after showing what each one frees."
                 : "Start the container system to prune.")
                .foregroundStyle(.secondary)
        }
    }

    private func displayPath(_ url: URL) -> String {
        (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}

// MARK: - Pieces

/// The three kinds of resource `container system df` measures, each with its colour
/// in the usage bar.
private enum Kind: CaseIterable {
    case images, containers, volumes

    var title: String {
        switch self {
        case .images: "Images"
        case .containers: "Containers"
        case .volumes: "Volumes"
        }
    }

    var systemImage: String {
        switch self {
        case .images: "square.stack.3d.up"
        case .containers: "shippingbox"
        case .volumes: "cylinder"
        }
    }

    var color: Color {
        switch self {
        case .images: .blue
        case .containers: .orange
        case .volumes: .purple
        }
    }

    /// "12 images, 5 in use"
    func countText(_ usage: DiskUsageSummary.Usage) -> String {
        let noun = switch self {
        case .images: usage.count == 1 ? "image" : "images"
        case .containers: usage.count == 1 ? "container" : "containers"
        case .volumes: usage.count == 1 ? "volume" : "volumes"
        }
        let active = self == .containers ? "running" : "in use"
        return "\(usage.count) \(noun), \(usage.active) \(active)"
    }

    func usage(in summary: DiskUsageSummary) -> DiskUsageSummary.Usage {
        switch self {
        case .images: summary.images
        case .containers: summary.containers
        case .volumes: summary.volumes
        }
    }
}

/// One bar split by kind, the reclaimable part of each drawn lighter.
private struct UsageBar: View {
    let usage: DiskUsageSummary

    var body: some View {
        GeometryReader { geometry in
            let total = max(Double(usage.totalBytes), 1)
            HStack(spacing: 2) {
                ForEach(Kind.allCases, id: \.self) { kind in
                    let part = kind.usage(in: usage)
                    if part.sizeBytes > 0 {
                        let width = max(4, geometry.size.width * Double(part.sizeBytes) / total)
                        HStack(spacing: 0) {
                            kind.color
                            kind.color.opacity(0.35)
                                .frame(width: width * part.reclaimableFraction)
                        }
                        .frame(width: width)
                        .help("\(kind.title): \(DiskSizeFormat.bytes(part.sizeBytes)), \(DiskSizeFormat.bytes(part.reclaimableBytes)) reclaimable")
                    }
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .background(Capsule().fill(.quaternary))
    }
}

private struct UsageRow: View {
    let kind: Kind
    let usage: DiskUsageSummary.Usage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: kind.systemImage)
                .foregroundStyle(kind.color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                Text(kind.countText(usage))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(DiskSizeFormat.bytes(usage.sizeBytes))
                    .monospacedDigit()
                Text(usage.reclaimableBytes > 0
                     ? "\(DiskSizeFormat.bytes(usage.reclaimableBytes)) reclaimable"
                     : "Nothing to reclaim")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}
