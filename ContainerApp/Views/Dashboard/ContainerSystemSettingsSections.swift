import SwiftUI
import AppKit

/// The container system's own settings (`config.toml`), read only: what new containers,
/// the builder and machines get by default, and the DNS, network and registry defaults.
/// They're changed by editing the file and restarting the container system.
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
        }
    }

    // MARK: Sections

    private func containersSection(_ containers: ContainerSystemSettings.Containers) -> some View {
        Section {
            LabeledContent("CPUs", value: "\(containers.cpus)")
            LabeledContent("Memory", value: StatsFormat.bytes(containers.memoryBytes))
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
            LabeledContent("CPUs", value: "\(builder.cpus)")
            LabeledContent("Memory", value: StatsFormat.bytes(builder.memoryBytes))
            LabeledContent("Rosetta", value: builder.rosetta ? "On" : "Off")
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
            footer("The virtual machine container build runs in. With Rosetta on, it can build x86-64 images.")
        }
    }

    private func machinesSection(_ machines: ContainerSystemSettings.Machines) -> some View {
        Section {
            LabeledContent("CPUs", value: "\(machines.cpus)")
            LabeledContent("Memory", value: StatsFormat.bytes(machines.memoryBytes))
            LabeledContent("Home folder", value: machines.homeMount.displayName)
            LabeledContent("Nested virtualization", value: machines.nestedVirtualization ? "On" : "Off")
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
            if settings.hasUnappliedChanges {
                HStack {
                    Label("config.toml changed since the container system started.", systemImage: "exclamationmark.triangle.fill")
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
                ? "Edit config.toml to change these settings, then restart the container system to apply them."
                : "No config.toml yet, so the container system uses its defaults. Create the file to change them, then restart the container system.")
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
