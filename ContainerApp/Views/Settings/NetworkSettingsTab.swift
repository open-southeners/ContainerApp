import SwiftUI

/// Settings → Network: the local DNS domains, the container network's subnets, and the
/// registries (the default one and the logins), in one place.
struct NetworkSettingsTab: View {
    @Environment(ContainersViewModel.self) private var model

    @State private var confirmingRestart = false

    private var settings: ContainerSystemSettings? { model.systemSettings }

    var body: some View {
        Form {
            DNSDomainsSection()
            if let settings {
                Section {
                    LabeledContent("IPv4 subnet", value: settings.networkSubnet ?? "Automatic")
                    LabeledContent("IPv6 subnet", value: settings.networkSubnetV6 ?? "Automatic")
                } header: {
                    Text("Container Network")
                } footer: {
                    Text("The addresses of the default network containers join. Change them in config.toml.")
                        .foregroundStyle(.secondary)
                }
            }
            RegistriesSection(defaultRegistry: settings?.registryDomain)
            if settings?.hasUnappliedChanges == true {
                Section {
                    HStack {
                        Label("Restart the container system to apply your changes.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Restart Container System…") { confirmingRestart = true }
                            .disabled(model.isLoading)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: model.systemStatus) {
            if model.systemSettings == nil { await model.loadSystemSettings() }
        }
        .confirmationDialog("Restart the container system?", isPresented: $confirmingRestart) {
            Button("Restart", role: .destructive) { Task { await model.restartSystem() } }
        } message: {
            Text("Running containers are stopped. The container system loads the edited config.toml when it starts again.")
        }
    }
}
