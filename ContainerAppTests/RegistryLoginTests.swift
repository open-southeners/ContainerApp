import Foundation
import Testing
@testable import ContainerApp

@Suite("Registry host names")
struct RegistryHostTests {

    @Test("What people type or paste becomes the host the CLI saves", arguments: [
        ("ghcr.io", "ghcr.io"),
        ("  GHCR.io ", "ghcr.io"),
        ("https://ghcr.io/", "ghcr.io"),
        ("https://ghcr.io/owner/image", "ghcr.io"),
        ("docker.io", RegistryHost.dockerHub),
        ("http://localhost:5000", "localhost:5000"),
        ("[::1]:5000", "[::1]:5000"),
    ])
    func normalizes(input: String, expected: String) {
        #expect(RegistryHost.normalized(input) == expected)
    }

    @Test("Things that aren't host names are refused", arguments: ["", "  ", "ghcr io", "-bad.example", "host:port", "https://"])
    func refuses(input: String) {
        #expect(RegistryHost.normalized(input) == nil)
    }

    @Test("Docker Hub is shown by name")
    func dockerHubName() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(RegistryLogin(host: RegistryHost.dockerHub, username: "u", created: date, modified: date).displayName == "Docker Hub")
        #expect(RegistryLogin(host: "quay.io", username: "u", created: date, modified: date).displayName == "quay.io")
    }

    @Test("Pull and push errors that want a login say where to sign in")
    func signInHints() {
        let missing = "HTTP request to https://ghcr.io/v2/o/i/manifests/latest failed with response: 401 Unauthorized. "
            + "Reason: access denied or wrong credentials, no credentials found for host ghcr.io"
        #expect(RegistryLoginErrors.withSignInHint(missing).hasSuffix("Sign in to ghcr.io in Settings → Registries."))
        let wrong = "HTTP request to https://quay.io/v2/o/i/manifests/1 failed with response: 401 Unauthorized. Reason: Unknown"
        #expect(RegistryLoginErrors.withSignInHint(wrong).hasSuffix("Check this registry's login in Settings → Registries."))
        #expect(RegistryLoginErrors.withSignInHint("image not found") == "image not found")
    }

    @Test("Wrong credentials point to access tokens where registries need them")
    func wrongCredentialHints() {
        #expect(RegistryLoginErrors.wrongCredentials(host: "ghcr.io").contains("read:packages"))
        #expect(RegistryLoginErrors.wrongCredentials(host: RegistryHost.dockerHub).contains("access token"))
        #expect(RegistryLoginErrors.wrongCredentials(host: "quay.io") == "quay.io turned down that username and password.")
    }
}

@MainActor
@Suite("Registry logins in the view model")
struct RegistryLoginViewModelTests {

    private func makeModel() -> ContainersViewModel {
        ContainersViewModel(
            runtime: MockContainerRuntime(),
            composeRuntime: MockComposeRuntime(),
            composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "RegistryLoginTests-\(UUID())")!)
        )
    }

    @Test("Signing in saves the login under the normalized host")
    func signIn() async {
        let model = makeModel()
        let failure = await model.signInToRegistry(host: "https://quay.io/", username: " me ", password: "token")
        #expect(failure == nil)
        let login = model.registryLogins.first { $0.host == "quay.io" }
        #expect(login?.username == "me")
    }

    @Test("Signing in again replaces the login")
    func update() async {
        let model = makeModel()
        _ = await model.signInToRegistry(host: "ghcr.io", username: "someone-else", password: "token")
        #expect(model.registryLogins.filter { $0.host == "ghcr.io" }.map(\.username) == ["someone-else"])
    }

    @Test("A refused sign-in says why and saves nothing")
    func wrongPassword() async {
        let model = makeModel()
        let failure = await model.signInToRegistry(host: "quay.io", username: "me", password: "wrong")
        #expect(failure?.contains("turned down") == true)
        await model.loadRegistryLogins()
        #expect(!model.registryLogins.contains { $0.host == "quay.io" })
    }

    @Test("Bad input is caught before asking the registry")
    func badInput() async {
        let model = makeModel()
        #expect(await model.signInToRegistry(host: "not a host", username: "me", password: "x")?.contains("isn't a registry host") == true)
        #expect(await model.signInToRegistry(host: "ghcr.io", username: " ", password: "x")?.contains("Enter a username") == true)
    }

    @Test("Signing out removes the login")
    func signOut() async {
        let model = makeModel()
        await model.loadRegistryLogins()
        #expect(model.registryLogins.contains { $0.host == "ghcr.io" })
        await model.signOutOfRegistry(host: "ghcr.io")
        #expect(!model.registryLogins.contains { $0.host == "ghcr.io" })
        #expect(model.registryError == nil)
    }
}
