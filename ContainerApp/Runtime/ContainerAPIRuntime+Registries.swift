import ContainerAPIClient
import ContainerizationOCI
import ContainerizationOS
import Foundation
import Security

// MARK: - Registry logins

/// `container registry login|logout|list`, through the same Keychain items the CLI
/// writes and the container system's image service reads for pulls and pushes
/// (`KeychainHelper` with the `com.apple.container.registry` security domain).
extension ContainerAPIRuntime {

    func listRegistryLogins() async throws -> [RegistryLogin] {
        let infos = try await RegistryKeychain.run { try $0.list() }
        return infos
            .map { RegistryLogin(host: $0.hostname, username: $0.username, created: $0.createdDate, modified: $0.modifiedDate) }
            .sorted { $0.host < $1.host }
    }

    func signInToRegistry(host: String, username: String, password: String) async throws {
        guard let url = URL(string: "https://\(host)"), let bareHost = url.host() else {
            throw ContainerRuntimeError.requestFailed(message: "“\(host)” isn't a registry host name.")
        }
        // What `container registry login` does: ping /v2/ with the credentials (the client
        // exchanges them for a token when the registry asks), and save them only if it works.
        let client = RegistryClient(
            host: bareHost,
            scheme: RequestScheme.https.rawValue,
            port: url.port,
            authentication: BasicAuthentication(username: username, password: password),
            retryOptions: .init(maxRetries: 3, retryInterval: 300_000_000, shouldRetry: { $0.status.code >= 500 })
        )
        do {
            try await client.ping()
        } catch {
            throw RegistryLoginErrors.signInError(error, host: host)
        }
        do {
            try await RegistryKeychain.run { try $0.save(hostname: host, username: username, password: password) }
        } catch {
            throw RegistryLoginErrors.keychainError(error, host: host, signingIn: true)
        }
    }

    func signOutOfRegistry(host: String) async throws {
        do {
            try await RegistryKeychain.run { try $0.delete(hostname: host) }
        } catch {
            throw RegistryLoginErrors.keychainError(error, host: host, signingIn: false)
        }
    }
}

/// The Keychain helper the CLI uses, called off the main actor: Security framework
/// calls are synchronous and can wait on `securityd`.
private enum RegistryKeychain {
    static func run<T: Sendable>(_ body: @escaping @Sendable (KeychainHelper) throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            try body(KeychainHelper(securityDomain: Constants.keychainID))
        }.value
    }
}

/// Plain-language messages for what goes wrong signing in or out.
enum RegistryLoginErrors {
    /// What the registry's answer to the credential check means.
    static func signInError(_ error: any Error, host: String) -> ContainerRuntimeError {
        if let error = error as? RegistryClient.Error {
            switch error {
            case .invalidStatus(_, let status, _) where status.code == 401 || status.code == 403:
                return .requestFailed(message: wrongCredentials(host: host))
            case .invalidStatus(_, let status, _) where status.code == 404:
                return .requestFailed(message: "\(host) doesn't answer like a container registry (it has no /v2/ API). Check the host name.")
            case .invalidStatus(_, let status, _):
                return .requestFailed(message: "\(host) answered \(status.code) \(status.reasonPhrase). Try again later.")
            case .insecureCredentialExchange:
                return .requestFailed(message: "Container won't send your password to \(host): the registry asked for it over an insecure connection or for a sign-in server outside its own domain.")
            }
        }
        return .requestFailed(message: "Couldn't reach \(host): \(error.localizedDescription)")
    }

    static func wrongCredentials(host: String) -> String {
        let hint = switch host {
        case RegistryHost.dockerHub: " Docker Hub accepts a personal access token as the password."
        case "ghcr.io": " GitHub needs a personal access token (classic) with the read:packages scope, or write:packages to push, as the password."
        default: ""
        }
        return "\(host) turned down that username and password.\(hint)"
    }

    /// Adds where to sign in to an image service error that says the registry wants a
    /// login: "no credentials found for host <host>" (not signed in), or a 401 with
    /// a saved login (wrong or expired). Other messages are returned as they are.
    static func withSignInHint(_ message: String) -> String {
        if let range = message.range(of: "no credentials found for host ") {
            let host = message[range.upperBound...].prefix { !$0.isWhitespace && $0 != "," && $0 != ")" }
            return message + " Sign in to \(host) in Settings → Registries."
        }
        if message.contains("401 Unauthorized") {
            return message + " Check this registry's login in Settings → Registries."
        }
        return message
    }

    /// Keychain failures. A login the `container` CLI saved belongs to it, and macOS
    /// won't let another app change or delete it (`errSecInvalidOwnerEdit`).
    static func keychainError(_ error: any Error, host: String, signingIn: Bool) -> ContainerRuntimeError {
        if case .unhandledError(let status) = error as? KeychainQuery.Error, status == errSecInvalidOwnerEdit {
            let action = signingIn ? "replace" : "remove"
            return .requestFailed(
                message: "The \(host) login was saved by the container command-line tool, so only it can \(action) it. "
                    + "Run “container registry logout \(host)” in Terminal\(signingIn ? ", then sign in here again" : "").")
        }
        return .requestFailed(message: "The Keychain refused: \(error.localizedDescription)")
    }
}
