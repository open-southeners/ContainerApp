import SwiftUI
import AppKit

/// The container system's own settings (`config.toml`): what new containers, the builder
/// and machines get by default, and the DNS, network and registry defaults. CPU, memory
/// and the on/off settings are edited here and saved to the file; the rest is shown only.
/// Changes apply when the container system restarts.
struct ContainerSystemSettingsSections: View {
    @Environment(ContainersViewModel.self) private var model

    @State private var confirmingRestart = false

    var body: some View {
        Group {
            if let settings = model.systemSettings {
                containersSection(settings.containers)
                networkSection(settings)
                builderSection(settings.builder)
                machinesSection(settings.machines)
                fileSection(settings)
            } else {
                placeholderSection
            }
        }
        .task(id: model.systemStatus) {
            await model.loadSystemSettings()
            await model.loadBuilderStatus()
        }
    }

    // MARK: Sections

    private func containersSection(_ containers: ContainerSystemSettings.Containers) -> some View {
        Section {
            ResourceSliderRow.cpus(value: containers.cpus) { save(.containerCPUs($0)) }
                .id(revision("container-cpus"))
            ResourceSliderRow.memory(bytes: containers.memoryBytes) { save(.containerMemory(bytes: $0)) }
                .id(revision("container-memory"))
            LabeledContent("DNS domain", value: containers.dnsDomain ?? "System default")
            LabeledContent("Nameservers", value: list(containers.nameservers, empty: "System default"))
            if !containers.searchDomains.isEmpty {
                LabeledContent("Search domains", value: list(containers.searchDomains))
            }
            if !containers.dnsOptions.isEmpty {
                LabeledContent("DNS options", value: list(containers.dnsOptions))
            }
        } header: {
            sectionHeader("Container Defaults")
        } footer: {
            footer("Used by new containers created without --cpus, --memory or DNS options.")
        }
    }

    private func networkSection(_ settings: ContainerSystemSettings) -> some View {
        Section {
            LabeledContent("Local DNS domain", value: settings.localDNSDomain ?? "None")
            LabeledContent("Default registry", value: settings.registryDomain)
            LabeledContent("IPv4 subnet", value: settings.networkSubnet ?? "Automatic")
            LabeledContent("IPv6 subnet", value: settings.networkSubnetV6 ?? "Automatic")
        } header: {
            sectionHeader("Network and Registry")
        } footer: {
            footer(settings.localDNSDomain.map { "Containers are reachable from this Mac as <name>.\($0)." }
                ?? "Image names without a registry, like alpine, are pulled from the default registry.")
        }
    }

    private func builderSection(_ builder: ContainerSystemSettings.Builder) -> some View {
        Section {
            BuilderStatusRows()
            ResourceSliderRow.cpus(value: builder.cpus) { save(.builderCPUs($0)) }
                .id(revision("builder-cpus"))
            ResourceSliderRow.memory(bytes: builder.memoryBytes) { save(.builderMemory(bytes: $0)) }
                .id(revision("builder-memory"))
            Toggle("Rosetta", isOn: Binding(get: { builder.rosetta }, set: { save(.builderRosetta($0)) }))
            LabeledContent("Image") {
                Text(builder.image)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(builder.image)
            }
        } header: {
            sectionHeader("Image Builder")
        } footer: {
            footer("The container builds run in, started by the first build and kept running between builds. With Rosetta on, it can build x86-64 images.")
        }
    }

    private func machinesSection(_ machines: ContainerSystemSettings.Machines) -> some View {
        Section {
            ResourceSliderRow.cpus(value: machines.cpus) { save(.machineCPUs($0)) }
                .id(revision("machine-cpus"))
            ResourceSliderRow.memory(bytes: machines.memoryBytes) { save(.machineMemory(bytes: $0)) }
                .id(revision("machine-memory"))
            Picker("Home folder", selection: Binding(get: { machines.homeMount }, set: { save(.machineHomeMount($0)) })) {
                ForEach(ContainerSystemSettings.Machines.HomeMount.allCases, id: \.self) { mount in
                    Text(mount.displayName).tag(mount)
                }
            }
            Toggle(
                "Nested virtualization",
                isOn: Binding(get: { machines.nestedVirtualization }, set: { save(.machineNestedVirtualization($0)) })
            )
        } header: {
            sectionHeader("Machine Defaults")
        } footer: {
            footer("Used by new container machine instances.")
        }
    }

    private func fileSection(_ settings: ContainerSystemSettings) -> some View {
        Section {
            LabeledContent("File") {
                Text(displayPath(settings.configFileURL))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack {
                if settings.configFileExists {
                    Button("Open config.toml") { NSWorkspace.shared.open(settings.configFileURL) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([settings.configFileURL]) }
                }
                Spacer()
                Button("Reload") { Task { await model.loadSystemSettings() } }
            }
            if let error = model.systemSettingsSaveError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
            }
            if settings.hasUnappliedChanges {
                HStack {
                    Label("Restart the container system to apply your changes.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Restart Container System…") { confirmingRestart = true }
                        .disabled(model.isLoading)
                }
            }
        } header: {
            sectionHeader("Configuration File")
        } footer: {
            footer(settings.configFileExists
                ? "Changes are saved to config.toml and apply when the container system restarts. Other settings can be changed by editing the file."
                : "No config.toml yet, so the container system uses its defaults. Changing a setting above creates it.")
        }
        .confirmationDialog("Restart the container system?", isPresented: $confirmingRestart) {
            Button("Restart", role: .destructive) { Task { await model.restartSystem() } }
        } message: {
            Text("Running containers are stopped. The container system loads the edited config.toml when it starts again.")
        }
    }

    @ViewBuilder
    private var placeholderSection: some View {
        Section {
            if let error = model.systemSettingsError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if model.systemStatus == .running {
                ProgressView().controlSize(.small)
            } else {
                Text("Start the container system to see its settings.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            sectionHeader("Container System")
        }
    }

    // MARK: Helpers

    private func save(_ edit: SystemSettingEdit) {
        Task { await model.updateSystemSetting(edit) }
    }

    /// A row id that changes on every settings reload, so a slider shows the saved value.
    private func revision(_ name: String) -> String {
        "\(name)-\(model.systemSettingsRevision)"
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
    }

    private func footer(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary)
    }

    private func list(_ values: [String], empty: String = "None") -> String {
        values.isEmpty ? empty : values.joined(separator: ", ")
    }

    /// The path with the home folder shortened to `~`.
    private func displayPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

/// The builder container's state with Start, Stop and Delete, like `container builder
/// status|start|stop|delete`, at the top of the Image Builder section.
private struct BuilderStatusRows: View {
    @Environment(ContainersViewModel.self) private var model
    @State private var confirmingDelete = false

    var body: some View {
        let builder = model.builderStatus
        LabeledContent {
            HStack(spacing: 8) {
                if let action = model.builderAction {
                    ProgressView().controlSize(.small)
                    Text("\(action)…").foregroundStyle(.secondary)
                } else {
                    buttons(builder)
                }
            }
            .controlSize(.small)
        } label: {
            Text("Builder")
            Text(statusText(builder))
        }
        if let builder, builder.isOutdated, model.builderAction == nil {
            Label("It runs with older settings and is recreated with the current ones at the next build.",
                  systemImage: "arrow.triangle.2.circlepath")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        if let error = model.builderError {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func buttons(_ builder: BuilderStatus?) -> some View {
        let isBuilding = model.imageBuild?.isRunning == true
        if builder?.state == .running {
            Button(builder?.isOutdated == true ? "Restart" : "Stop") {
                Task {
                    if builder?.isOutdated == true { await model.startBuilder() } else { await model.stopBuilder() }
                }
            }
            .help(builder?.isOutdated == true
                  ? "Recreate the builder with the current settings"
                  : "Stop the builder to free its CPUs and memory; the next build starts it again")
            .disabled(isBuilding)
        } else if model.builderStatusLoaded {
            Button("Start") { Task { await model.startBuilder() } }
                .help("Start the builder now so the next build doesn't wait for it")
                .disabled(isBuilding)
        }
        if builder != nil {
            Button("Delete…", role: .destructive) { confirmingDelete = true }
                .disabled(isBuilding)
                .confirmationDialog("Delete the builder?", isPresented: $confirmingDelete) {
                    Button("Delete", role: .destructive) { Task { await model.deleteBuilder() } }
                } message: {
                    Text("Its build cache goes with it, so the next build starts from scratch. The next build creates the builder again.")
                }
        }
    }

    private func statusText(_ builder: BuilderStatus?) -> String {
        guard model.builderStatusLoaded else { return "Checking…" }
        guard let builder else { return "Not created yet; the first build creates it" }
        var parts = [builder.state.displayName, builder.resourcesText]
        if let address = builder.address { parts.append(address) }
        return parts.joined(separator: " · ")
    }
}
