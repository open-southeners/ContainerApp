import AppKit
import SwiftUI

/// Networks section of the dashboard: the networks table, with the selected
/// network's details below. Shown inside a `SystemStatusGate`, like Volumes.
struct NetworksView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The network pending a delete confirmation.
    @State private var networkToDelete: NetworkSummary?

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
                    NetworkDetailPanel(network: selected) { networkToDelete = selected }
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
            "Delete \"\(networkToDelete?.name ?? "")\"?",
            isPresented: Binding(get: { networkToDelete != nil }, set: { if !$0 { networkToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let network = networkToDelete {
                    Task { await model.deleteNetwork(network) }
                }
                networkToDelete = nil
            }
            Button("Cancel", role: .cancel) { networkToDelete = nil }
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
                Button("Delete…", role: .destructive) { networkToDelete = network }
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

/// The selected network: its mode, addresses and the containers attached to it,
/// each a link to the container with its address while it runs.
struct NetworkDetailPanel: View {
    @Environment(ContainersViewModel.self) private var model
    let network: NetworkSummary
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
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
                .layoutPriority(1)

                Spacer()

                DetailActionButton(title: "Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    .disabled(network.isBuiltin || network.isInUse)
                    .help(deleteHelp)
                    .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
                    field("Mode", modeDescription)
                    field("Subnet", network.ipv4Subnet, monospaced: true)
                    field("Gateway", network.ipv4Gateway, monospaced: true)
                    if let ipv6 = network.ipv6Subnet {
                        field("IPv6 subnet", ipv6, monospaced: true)
                    }
                    field("Created", network.createdAt?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown")
                    GridRow {
                        Text("Containers").foregroundStyle(.secondary)
                        if network.members.isEmpty {
                            Text("None attached")
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(network.members, id: \.containerID) { member in
                                    memberRow(member)
                                }
                            }
                        }
                    }
                    let labels = network.labels.filter { $0.key != "com.apple.container.resource.role" }
                    if !labels.isEmpty {
                        GridRow {
                            Text("Labels").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(labels.sorted(by: { $0.key < $1.key }), id: \.key) { label in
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

    private var modeDescription: String {
        switch network.mode {
        case .nat: "NAT: containers reach the internet through this Mac"
        case .hostOnly: "Host only: containers reach each other and this Mac only"
        }
    }

    private var deleteHelp: String {
        if network.isBuiltin { return "The built-in network can't be deleted" }
        if network.isInUse { return "Delete the containers attached to it first" }
        return "Delete"
    }

    private func field(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func memberRow(_ member: NetworkSummary.Member) -> some View {
        if let container = model.containers.first(where: { $0.id == member.containerID }) {
            HStack(spacing: 6) {
                Button(container.name) { model.showContainer(id: container.id) }
                    .buttonStyle(.link)
                if let address = member.ipv4Address {
                    Text(address)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Label(container.state.displayName, systemImage: container.state.systemImage)
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(container.state.color)
                }
            }
        } else {
            // A container the app hides (a machine or cluster node).
            Text(member.containerID).foregroundStyle(.secondary)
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
