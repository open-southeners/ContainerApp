import Foundation

/// A `ToolchainInstalling` that installs nothing: it reports scripted statuses and
/// records what it was asked to do. For tests and `CONTAINER_APP_DEMO=1`.
actor MockToolchainInstaller: ToolchainInstalling {
    /// What `detect()` returns, in turn; the last one repeats.
    private var statuses: [ToolchainStatus]
    /// Every call, as a short description (`download container-1.7.1-…pkg`, `brew install container`).
    private(set) var calls: [String] = []
    /// A call (by its description's prefix) that throws instead.
    private var failure: (prefix: String, error: any Error)?

    init(statuses: [ToolchainStatus]) {
        self.statuses = statuses.isEmpty ? [.empty] : statuses
    }

    init(status: ToolchainStatus) {
        self.init(statuses: [status])
    }

    func fail(_ prefix: String, with error: any Error) {
        failure = (prefix, error)
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if let failure, call.hasPrefix(failure.prefix) { throw failure.error }
    }

    func detect() async -> ToolchainStatus {
        calls.append("detect")
        return statuses.count > 1 ? statuses.removeFirst() : statuses[0]
    }

    func download(_ file: ToolDownload, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try record("download \(file.url.lastPathComponent)")
        progress(1)
        return URL(filePath: "/mock/downloads").appending(path: file.url.lastPathComponent)
    }

    func stopSystem(cli: URL) async throws {
        try record("stop \(cli.path)")
    }

    func runAdministratorInstall(_ actions: AdministratorActions, containerPackage: URL?, composeBinary: URL?) async throws {
        var parts: [String] = []
        if actions.installContainerPackage { parts.append("package=\(containerPackage?.lastPathComponent ?? "nil")") }
        if actions.installComposeBinary { parts.append("compose=\(composeBinary?.lastPathComponent ?? "nil")") }
        try record("admin " + parts.joined(separator: " "))
    }

    func brew(_ arguments: [String], output: @escaping @Sendable (String) -> Void) async throws {
        try record((["brew"] + arguments).joined(separator: " "))
        output("==> \(arguments.joined(separator: " "))\n")
    }

    func startSystem(cli: URL, installKernel: Bool, output: @escaping @Sendable (String) -> Void) async throws {
        try record("start \(cli.path)\(installKernel ? " kernel" : "")")
    }

    func removeDownloads() async {
        calls.append("remove downloads")
    }
}

extension ToolchainStatus {
    /// Everything installed and up to date, as the demo shows it.
    static let demo = ToolchainStatus(
        container: InstalledTool(
            url: URL(filePath: "/opt/homebrew/bin/container"),
            version: ToolchainRequirements.container.recommended.description,
            source: .homebrew
        ),
        compose: InstalledTool(
            url: URL(filePath: "/opt/homebrew/bin/container-compose"),
            version: ToolchainRequirements.compose.recommended.description,
            source: .homebrew
        ),
        homebrew: URL(filePath: "/opt/homebrew/bin/brew"),
        systemRunning: true,
        hasKernel: true
    )
}
