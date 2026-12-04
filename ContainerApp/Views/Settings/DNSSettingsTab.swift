import SwiftUI

/// Settings → DNS: the local DNS domains this Mac resolves container names under
/// (`container system dns`), and which one new containers get a name in. Adding and
/// deleting a domain asks for an administrator password; the default is saved to
/// `config.toml` and applies when the container system restarts.
struct DNSSettingsTab: View {
    @Environment(ContainersViewModel.self) private var model

    @State private var newDomain = ""
    @State private var domainToDelete: String?
    @State private var confirmingRestart = false

    private var trimmedDomain: String {
        newDomain.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private var defaultDomain: String? { model.systemSettings?.localDNSDomain }

    var body: some View {
        Form {
            domainsSection
            if model.systemSettings?.hasUnappliedChanges == true {
                restartSection
            }
        }
        .formStyle(.grouped)
        .task {
            await model.loadDNSDomains()
        }
        .task(id: model.systemStatus) {
            if model.systemSettings == nil { await model.loadSystemSettings() }
        }
        .confirmationDialog(
            "Delete the domain “\(domainToDelete ?? "")”?",
            isPresented: Binding(get: { domainToDelete != nil }, set: { if !$0 { domainToDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let domain = domainToDelete {
                    Task { await model.deleteDNSDomain(domain) }
                }
                domainToDelete = nil
            }
            Button("Cancel", role: .cancel) { domainToDelete = nil }
        } message: {
            Text(domainToDelete == defaultDomain
                 ? "It's the default domain: container names under it stop resolving on this Mac. macOS asks for an administrator password."
                 : "Container names under it stop resolving on this Mac. macOS asks for an administrator password.")
        }
        .confirmationDialog("Restart the container system?", isPresented: $confirmingRestart) {
            Button("Restart", role: .destructive) { Task { await model.restartSystem() } }
        } message: {
            Text("Running containers are stopped. The container system uses the new default domain when it starts again.")
        }
    }

    // MARK: Sections

    private var domainsSection: some View {
        Section {
            if model.dnsDomains.isEmpty {
                Text("No local domains yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.dnsDomains, id: \.self) { domain in
                domainRow(domain)
            }

            HStack {
                TextField("New domain", text: $newDomain, prompt: Text("e.g. test"))
                    .labelsHidden()
                    .onSubmit(add)
                Button("Add Domain", action: add)
                    .disabled(!canAdd)
            }
            if !trimmedDomain.isEmpty, !LocalDNSDomains.isValid(trimmedDomain) {
                Text("Use lowercase letters, digits and “-”, with dots between parts, e.g. test or dev.local.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }

            if model.isChangingDNS {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for the administrator password…")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
            if let error = model.dnsError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        } header: {
            Text("Local DNS Domains")
        } footer: {
            Text(footerText)
                .foregroundStyle(.secondary)
        }
    }

    private var restartSection: some View {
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

    private func domainRow(_ domain: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
            Text(domain)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            if domain == defaultDomain {
                Text("Default")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.tint.opacity(0.15), in: Capsule())
                    .foregroundStyle(.tint)
            }
            Spacer()
            if domain != defaultDomain {
                Button("Make Default") {
                    Task { await model.updateSystemSetting(.localDNSDomain(domain)) }
                }
                .disabled(model.systemSettings == nil)
                .help(model.systemSettings == nil
                      ? "Start the container system to change the default domain"
                      : "New containers get a name under \(domain)")
            }
            Button {
                domainToDelete = domain
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(model.isChangingDNS)
            .help("Delete \(domain)")
        }
    }

    private var footerText: String {
        let example = defaultDomain.map { "Containers are reachable from this Mac by name, e.g. web.\($0). " } ?? ""
        return example + "Adding or deleting a domain asks for an administrator password; the default is saved to config.toml."
    }

    private var canAdd: Bool {
        LocalDNSDomains.isValid(trimmedDomain)
            && !model.dnsDomains.contains(trimmedDomain)
            && !model.isChangingDNS
    }

    private func add() {
        guard canAdd else { return }
        let domain = trimmedDomain
        newDomain = ""
        Task { await model.createDNSDomain(domain) }
    }
}
