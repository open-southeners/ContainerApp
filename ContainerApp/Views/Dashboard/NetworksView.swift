import AppKit
import SwiftUI

/// Networks section of the dashboard: the networks table, with the selected
/// network's details below. Shown inside a `SystemStatusGate`, like Volumes.
struct NetworksView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The network pending a delete confirmation.

    var body: some View {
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

                if model.networks.isEmpty {
                    EmptyStateView(
                        title: "No Networks",
                        systemImage: "point.3.connected.trianglepath.dotted",
                        description: "The default network appears once the container system has started."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.sortedNetworks.isEmpty {
                    ContentUnavailableView.search(text: model.networkSearchText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    table
                }
            }

            Group {
                if let selected = model.selectedNetwork {
                    NetworkDetailPanel(network: selected) { model.networkToDelete = selected }
                } else {
                    ContentUnavailableView(
                        "No Network Selected",
                        systemImage: "point.3.connected.trianglepath.dotted",
                        description: Text("Select a network from the list above to view its details.")
                    )
                }
            }
            .frame(maxWidth: .infinity, minHeight: 200, idealHeight: 240)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .confirmationDialog(
            "Delete \"\(model.networkToDelete?.name ?? "")\"?",
            isPresented: Binding(get: { model.networkToDelete != nil }, set: { if !$0 { model.networkToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let network = model.networkToDelete {
                    Task { await model.deleteNetwork(network) }
                }
                model.networkToDelete = nil
            }
            Button("Cancel", role: .cancel) { model.networkToDelete = nil }
        } message: {
            Text("Containers can no longer be attached to it.")
        }
    }

    private var table: some View {
        @Bindable var model = model
        return Table(model.sortedNetworks, selection: $model.selectedNetworkName, sortOrder: $model.networkSortOrder) {
            TableColumn("Name", value: \.name) { network in
                HStack(spacing: 6) {
                    Text(network.name)
                        .fontWeight(.medium)
                    if network.isBuiltin {
                        Text("Built-in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            TableColumn("Mode", value: \.mode.displayName) { network in
                Text(network.mode.displayName)
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 90)

            TableColumn("Subnet", value: \.ipv4Subnet) { network in
                Text(network.ipv4Subnet)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .width(min: 110, ideal: 140)

            TableColumn("Containers", sortUsing: KeyPathComparator(\.memberCount)) { network in
                Text(membersText(network))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            TableColumn("Created", sortUsing: KeyPathComparator(\.createdSortKey)) { network in
                Text(network.createdAt?.formatted(.relative(presentation: .named)) ?? "–")
                    .foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 120)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu(forSelectionType: String.self) { names in
            if let name = names.first, let network = model.networks.first(where: { $0.name == name }) {
                Button("Copy Subnet") { copy(network.ipv4Subnet) }
                Divider()
                Button("Delete…", role: .destructive) { model.networkToDelete = network }
                    .disabled(network.isBuiltin || network.isInUse)
            }
        } primaryAction: { names in
            model.selectedNetworkName = names.first
        }
    }

    /// Container names, as the table shows them.
    private func membersText(_ network: NetworkSummary) -> String {
        guard network.isInUse else { return "–" }
        return network.members
            .map { member in model.containers.first { $0.id == member.containerID }?.name ?? member.containerID }
            .joined(separator: ", ")
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Detail panel

/// The selected network, laid out like the image, container and volume panels.
/// Header: name with Built-in and In Use badges on the left, Delete on the right.
/// Body: grouped sections with the network's mode and addresses, the containers
/// attached to it (each a link to the container, with its address while it runs)
/// and its labels.
struct NetworkDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let network: NetworkSummary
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
                    Text(network.name)
                        .font(.headline)
                        .textSelection(.enabled)
                    Text(network.isBuiltin ? "Built-in network" : "Network")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

                BadgeStack(badges: [
                    network.isBuiltin ? StatusBadge(title: "Built-in", systemImage: "lock.fill", color: .blue,
                                                    help: "The container system's own network: it can't be deleted") : nil,
                    network.isInUse ? .inUse : nil,
                ].compactMap { $0 })

                Spacer()

                ViewThatFits(in: .horizontal) {
                    deleteButton(iconOnly: false)
                    deleteButton(iconOnly: true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            // MARK: Overview
            Form {
                generalSection
                addressesSection
                containersSection
                if !labels.isEmpty {
                    labelsSection
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Labels, without the runtime's own role label (shown as the Built-in badge).
    private var labels: [(key: String, value: String)] {
        network.labels
            .filter { $0.key != "com.apple.container.resource.role" }
            .sorted { $0.key < $1.key }
    }

    private func deleteButton(iconOnly: Bool) -> some View {
        DetailActionButton(title: "Delete", systemImage: "trash", role: .destructive, iconOnly: iconOnly, action: onDelete)
            .disabled(network.isBuiltin || network.isInUse)
            .help(deleteHelp)
            .lineLimit(1)
            .fixedSize()
    }

    private var deleteHelp: String {
        if network.isBuiltin { return "The built-in network can't be deleted" }
        if network.isInUse { return "Delete the containers attached to it first" }
        return "Delete"
    }

    // MARK: Sections

    private var generalSection: some View {
        Section("General") {
            LabeledContent("Name") {
                ActionValueButton.copy(network.name, monospaced: true, what: "the network name")
            }
            LabeledContent("Mode") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(network.mode.displayName)
                    Text(modeDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            row("Created", network.createdAt.map(Self.dateFormatter.string(from:)) ?? "–")
        }
    }

    private var addressesSection: some View {
        Section("Addresses") {
            LabeledContent("Subnet") {
                ActionValueButton.copy(network.ipv4Subnet, monospaced: true, what: "the subnet")
            }
            LabeledContent("Gateway") {
                ActionValueButton.copy(network.ipv4Gateway, monospaced: true, what: "the gateway address")
            }
            if let ipv6 = network.ipv6Subnet {
                LabeledContent("IPv6 Subnet") {
                    ActionValueButton.copy(ipv6, monospaced: true, what: "the IPv6 subnet")
                }
            }
        }
    }

    private var containersSection: some View {
        Section("Containers") {
            if network.members.isEmpty {
                Text("None attached").foregroundStyle(.secondary)
            }
            ForEach(network.members, id: \.containerID) { member in
                memberRow(member)
            }
        }
    }

    private var labelsSection: some View {
        Section {
            DisclosureGroup("Labels (\(labels.count))", isExpanded: $showsLabels) {
                ForEach(labels, id: \.key) { label in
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

    private var modeDescription: String {
        switch network.mode {
        case .nat: "Containers reach the internet through this Mac"
        case .hostOnly: "Containers reach each other and this Mac only"
        }
    }

    /// An attached container, linking to it, with its state and address.
    @ViewBuilder
    private func memberRow(_ member: NetworkSummary.Member) -> some View {
        if let container = model.containers.first(where: { $0.id == member.containerID }) {
            LabeledContent {
                VStack(alignment: .trailing, spacing: 2) {
                    ActionValueButton(text: container.name, systemImage: "arrow.right.circle", help: "Show this container") {
                        model.showContainer(id: container.id)
                    }
                    if let address = member.ipv4Address {
                        Text(address)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            } label: {
                Label(container.state.displayName, systemImage: container.state.systemImage)
                    .foregroundStyle(container.state.color)
            }
        } else {
            // A container the app hides (a machine or cluster node).
            LabeledContent("Hidden container") {
                Text(member.containerID)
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

// MARK: - New network sheet

/// Asks for a name, a mode and optionally a subnet, then creates the network.
struct NewNetworkSheet: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var mode: NetworkSummary.Mode = .nat
    @State private var subnet = ""
    @State private var isCreating = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var trimmedSubnet: String { subnet.trimmingCharacters(in: .whitespaces) }

    /// The runtime's own rule for network names.
    private var isNameValid: Bool {
        trimmedName.wholeMatch(of: /[a-z0-9](?:[a-z0-9._-]{0,61}[a-z0-9])?/) != nil
    }

    /// Empty (the system picks one) or an IPv4 CIDR such as 192.168.100.0/24.
    private var isSubnetValid: Bool {
        trimmedSubnet.isEmpty
            || trimmedSubnet.wholeMatch(of: /(\d{1,3}\.){3}\d{1,3}\/\d{1,2}/) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Network")
                .font(.headline)

            Form {
                TextField("Name", text: $name, prompt: Text("e.g. backend"))
                Picker("Mode", selection: $mode) {
                    Text("NAT").tag(NetworkSummary.Mode.nat)
                    Text("Host only").tag(NetworkSummary.Mode.hostOnly)
                }
                .pickerStyle(.segmented)
                TextField("Subnet", text: $subnet, prompt: Text("Automatic"))
            }
            .formStyle(.columns)
            .onSubmit(create)

            Text(hint)
                .font(.caption)
                .foregroundStyle(isNameValid || trimmedName.isEmpty ? (isSubnetValid ? Color.secondary : Color.orange) : Color.orange)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isNameValid || !isSubnetValid || isCreating)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var hint: String {
        if !trimmedName.isEmpty, !isNameValid {
            return "Use lowercase letters, digits, “.”, “_” and “-”, starting and ending with a letter or digit."
        }
        if !isSubnetValid {
            return "Write the subnet as an IPv4 range, e.g. 192.168.100.0/24, or leave it empty."
        }
        switch mode {
        case .nat:
            return "Containers on it reach the internet through this Mac. Attach one with --network \(trimmedName.isEmpty ? "name" : trimmedName)."
        case .hostOnly:
            return "Containers on it reach each other and this Mac, but not the internet."
        }
    }

    private func create() {
        guard isNameValid, isSubnetValid, !isCreating else { return }
        isCreating = true
        Task {
            await model.createNetwork(named: trimmedName, mode: mode, ipv4Subnet: trimmedSubnet)
            dismiss()
        }
    }
}
