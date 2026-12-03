import SwiftUI
import AppKit

/// Overview tab: everything known about the selected container, in sections.
///
/// The basics (from the container list) show at once; the rest comes from
/// `inspect`, which the detail panel loads. Environment variables have their own
/// view. Copy JSON copies the same JSON `container inspect` prints.
struct ContainerOverviewView: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    @State private var showsLabels = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    /// Details only when they belong to this container (selection may be changing).
    private var details: ContainerDetails? {
        guard let inspection = model.inspection,
              model.selectedContainerID == container.id else { return nil }
        return inspection.details
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            Form {
                generalSection
                if let details {
                    processSection(details)
                    resourcesSection(details)
                    networkSection(details)
                    storageSection(details)
                    if !details.labels.isEmpty {
                        labelsSection(details)
                    }
                    advancedSection(details)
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
                Task { await model.inspect(container) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)

            Button {
                guard let json = model.inspection?.json else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(json, forType: .string)
            } label: {
                Label("Copy JSON", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .disabled(details == nil)
            .help("Copy the container's configuration as JSON, as `container inspect` prints it")

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    // MARK: Sections

    private var generalSection: some View {
        Section("General") {
            LabeledContent("ID") {
                ActionValueButton.copy(container.id, monospaced: true, what: "the container ID")
            }
            imageRow
            if let details {
                row("Image Digest", details.imageDigest, monospaced: true)
                row("Platform", details.platform)
            }
            row("State", container.state.displayName)
            row("Created", container.createdAt.map(Self.dateFormatter.string(from:)) ?? "–")
            row("Started", container.startedAt.map(Self.dateFormatter.string(from:)) ?? "–")
        }
    }

    /// The image, linking to it in Images while it's still there.
    @ViewBuilder
    private var imageRow: some View {
        let reference = details?.imageReference ?? container.imageReference
        if let reference, let image = model.image(withReference: reference) {
            LabeledContent("Image") {
                ActionValueButton(text: reference, systemImage: "arrow.right.circle", help: "Show this image in Images") {
                    model.showImage(image)
                }
            }
        } else {
            row("Image", reference ?? container.image)
        }
    }

    private func processSection(_ details: ContainerDetails) -> some View {
        Section("Process") {
            row("Command", details.command, monospaced: true)
            row("Working Directory", details.workingDirectory, monospaced: true)
            row("User", details.user)
            row("Terminal", details.terminal ? "Yes" : "No")
            if let signal = details.stopSignal {
                row("Stop Signal", signal)
            }
        }
    }

    private func resourcesSection(_ details: ContainerDetails) -> some View {
        Section("Resources") {
            row("CPUs", "\(details.cpus)")
            row("Memory", Self.bytes(details.memoryBytes))
            if let storage = details.storageBytes {
                row("Storage", Self.bytes(storage))
            }
        }
    }

    @ViewBuilder
    private func networkSection(_ details: ContainerDetails) -> some View {
        Section("Network") {
            if details.publishedPorts.isEmpty {
                row("Ports", "–")
            } else {
                LabeledContent("Ports") {
                    VStack(alignment: .trailing, spacing: 4) {
                        ForEach(details.publishedPorts) { port in
                            if let url = port.browserURL {
                                ActionValueButton.openInBrowser(port.text, url: url)
                            } else {
                                Text(port.text)
                                    .font(.system(.body, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if !details.publishedSockets.isEmpty {
                row("Sockets", details.publishedSockets.joined(separator: "\n"), monospaced: true)
            }
            if let dns = details.dns {
                if !dns.nameservers.isEmpty {
                    row("DNS Servers", dns.nameservers.joined(separator: ", "), monospaced: true)
                }
                if let domain = dns.domain, !domain.isEmpty {
                    row("DNS Domain", domain)
                }
                if !dns.searchDomains.isEmpty {
                    row("Search Domains", dns.searchDomains.joined(separator: ", "))
                }
                if !dns.options.isEmpty {
                    row("DNS Options", dns.options.joined(separator: ", "))
                }
            }
        }

        ForEach(details.networks) { network in
            Section("Network “\(network.name)”") {
                row("Hostname", network.hostname)
                addressRow("IPv4 Address", network.ipv4Address, what: "the IPv4 address")
                addressRow("Gateway", network.ipv4Gateway, what: "the gateway address")
                if let ipv6 = network.ipv6Address {
                    addressRow("IPv6 Address", ipv6, what: "the IPv6 address")
                }
                if let mac = network.macAddress {
                    LabeledContent("MAC Address") {
                        ActionValueButton.copy(mac, monospaced: true, what: "the MAC address")
                    }
                }
                if let mtu = network.mtu {
                    row("MTU", "\(mtu)")
                }
            }
        }
    }

    private func storageSection(_ details: ContainerDetails) -> some View {
        Section("Storage") {
            row("Root Filesystem", details.readOnlyRootFilesystem ? "Read-only" : "Read-write")
            if details.mounts.isEmpty {
                row("Mounts", "–")
            }
            ForEach(details.mounts) { mount in
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        if let url = mount.hostURL {
                            ActionValueButton.showInFinder(mount.source, url: url)
                        } else {
                            Text(mount.source)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        Text(([mount.kind] + mount.options).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Text(mount.destination)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func labelsSection(_ details: ContainerDetails) -> some View {
        Section {
            DisclosureGroup("Labels (\(details.labels.count))", isExpanded: $showsLabels) {
                keyValueRows(details.labels)
            }
        }
    }

    private func advancedSection(_ details: ContainerDetails) -> some View {
        Section("Advanced") {
            row("Runtime", details.runtimeHandler, monospaced: true)
            row("Rosetta", details.rosetta ? "On" : "Off")
            row("SSH Agent Forwarding", details.ssh ? "On" : "Off")
            row("Nested Virtualization", details.virtualization ? "On" : "Off")
            row("Init Process", details.useInit ? "On" : "Off")
            if !details.capabilitiesAdded.isEmpty {
                row("Capabilities Added", details.capabilitiesAdded.joined(separator: ", "), monospaced: true)
            }
            if !details.capabilitiesDropped.isEmpty {
                row("Capabilities Dropped", details.capabilitiesDropped.joined(separator: ", "), monospaced: true)
            }
        }
    }

    // MARK: Helpers

    /// An address that copies without its prefix length (`/24`) when clicked.
    @ViewBuilder
    private func addressRow(_ label: String, _ address: String?, what: String) -> some View {
        if let address {
            LabeledContent(label) {
                ActionValueButton.copy(
                    address,
                    value: ContainerDetails.addressWithoutPrefix(address),
                    monospaced: true,
                    what: what
                )
            }
        } else {
            row(label, "–")
        }
    }

    private func row(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func keyValueRows(_ entries: [ContainerDetails.KeyValue]) -> some View {
        if entries.isEmpty {
            Text("None").foregroundStyle(.secondary)
        }
        // Indexed by position: an environment may repeat a key.
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            LabeledContent {
                Text(entry.value)
                    .font(.system(.body, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            } label: {
                Text(entry.key)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }

    private static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .memory)
    }
}
