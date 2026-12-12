import SwiftUI

/// Settings → Network → Registries: the default registry and the registries this Mac is
/// signed in to, like `container registry list`, with sign-in and sign-out. Logins live in the Keychain items the
/// `container` CLI uses, so signing in here or in Terminal is the same thing, and pulls,
/// pushes, builds and runs from any of them use it.
struct RegistriesSection: View {
    @Environment(ContainersViewModel.self) private var model
    /// `[registry] domain` from config.toml, where names without a registry are pulled from.
    var defaultRegistry: String?

    /// The sign-in sheet's starting values; nil while it's closed.
    @State private var signIn: RegistrySignInSheet.Prefill?
    @State private var loginToRemove: RegistryLogin?

    var body: some View {
        Section {
            if let defaultRegistry {
                LabeledContent("Default registry", value: defaultRegistry)
            }
            if model.registryLogins.isEmpty {
                Text("Not signed in to any registry. Public images need no sign-in.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.registryLogins) { login in
                loginRow(login)
            }
            HStack {
                Spacer()
                Button("Sign In to a Registry…") { signIn = .init() }
            }
            if let error = model.registryError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.footnote)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Registries")
        } footer: {
            Text("""
                Image names without a registry, like alpine, are pulled from the default registry. \
                Pulls, pushes, builds and runs use the logins to reach private images. They're saved in your \
                Keychain, shared with `container registry login`. The first time the container system uses \
                a login, macOS may ask to let “container-core-images” use it: choose Always Allow.
                """)
                .foregroundStyle(.secondary)
        }
        .task { await model.loadRegistryLogins() }
        .sheet(item: $signIn) { prefill in
            RegistrySignInSheet(prefill: prefill)
        }
        .confirmationDialog(
            "Sign out of \(loginToRemove?.displayName ?? "")?",
            isPresented: Binding(get: { loginToRemove != nil }, set: { if !$0 { loginToRemove = nil } }),
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                if let login = loginToRemove {
                    Task { await model.signOutOfRegistry(host: login.host) }
                }
                loginToRemove = nil
            }
            Button("Cancel", role: .cancel) { loginToRemove = nil }
        } message: {
            Text("The saved password or token is deleted from the Keychain. Private images on \(loginToRemove?.host ?? "it") can't be pulled or pushed until you sign in again.")
        }
    }

    private func loginRow(_ login: RegistryLogin) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.badge.key")
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(login.displayName)
                    .fontWeight(.medium)
                Text(subtitle(for: login))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer()
            Button("Update…") {
                signIn = .init(host: login.host, username: login.username)
            }
            .help("Sign in again with a new password or token")
            Button {
                loginToRemove = login
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(.borderless)
            .help("Sign out of \(login.displayName)")
        }
    }

    private func subtitle(for login: RegistryLogin) -> String {
        let host = login.displayName == login.host ? "" : "\(login.host) · "
        let date = login.modified.formatted(.dateTime.day().month(.abbreviated).year())
        return "\(host)\(login.username) · signed in \(date)"
    }
}

/// Signs in to a registry, like `container registry login`: checks the credentials
/// with the registry, then saves them. Stays open with the reason when it fails.
struct RegistrySignInSheet: View {
    struct Prefill: Identifiable {
        var host = ""
        var username = ""
        var id: String { host }
    }

    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var host: String
    @State private var username: String
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var error: String?
    private let isUpdate: Bool

    /// Registries people sign in to most, offered as one-click hosts.
    private static let common: [(name: String, host: String)] = [
        ("Docker Hub", "docker.io"),
        ("GitHub", "ghcr.io"),
        ("GitLab", "registry.gitlab.com"),
        ("Quay", "quay.io"),
    ]

    init(prefill: Prefill) {
        _host = State(initialValue: RegistryHost.isDockerHub(prefill.host) ? "docker.io" : prefill.host)
        _username = State(initialValue: prefill.username)
        isUpdate = !prefill.host.isEmpty
    }

    private var canSignIn: Bool {
        !isSigningIn
            && RegistryHost.normalized(host) != nil
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    TextField("Registry", text: $host, prompt: Text("ghcr.io"))
                        .disabled(isUpdate || isSigningIn)
                    if !isUpdate {
                        HStack(spacing: 6) {
                            ForEach(Self.common, id: \.host) { registry in
                                Button(registry.name) { host = registry.host }
                                    .controlSize(.small)
                            }
                        }
                    }
                    if !host.trimmingCharacters(in: .whitespaces).isEmpty, RegistryHost.normalized(host) == nil {
                        Text("Enter a host name, with a port if it has one, e.g. ghcr.io or localhost:5000.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    TextField("Username", text: $username)
                        .textContentType(.username)
                        .disabled(isSigningIn)
                    SecureField("Password or token", text: $password)
                        .textContentType(.password)
                        .disabled(isSigningIn)
                        .onSubmit(submit)
                } footer: {
                    Text(hint)
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Section {
                        Label(error, systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if isSigningIn {
                    ProgressView().controlSize(.small)
                    Text("Checking with the registry…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isUpdate ? "Update" : "Sign In", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSignIn)
            }
            .padding([.horizontal, .bottom], 20)
            .padding(.top, 4)
        }
        .frame(width: 460)
        .navigationTitle(isUpdate ? "Update Registry Login" : "Sign In to a Registry")
    }

    private var hint: String {
        switch RegistryHost.normalized(host) {
        case RegistryHost.dockerHub:
            "Use your Docker ID and a personal access token from Docker Hub's account settings."
        case "ghcr.io":
            "Use your GitHub username and a personal access token (classic) with read:packages, or write:packages to push."
        case "registry.gitlab.com":
            "Use your GitLab username and a personal or deploy token with read_registry, or write_registry to push."
        default:
            "Container checks the login with the registry over HTTPS before saving it."
        }
    }

    private func submit() {
        guard canSignIn else { return }
        isSigningIn = true
        error = nil
        Task {
            let failure = await model.signInToRegistry(host: host, username: username, password: password)
            isSigningIn = false
            if let failure {
                error = failure
            } else {
                dismiss()
            }
        }
    }
}
