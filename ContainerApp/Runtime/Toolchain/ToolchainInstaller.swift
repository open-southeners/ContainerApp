import CryptoKit
import Foundation

// MARK: - Seam

/// Finds, downloads and installs the tools the app drives (`container`,
/// `container-compose`). The setup window runs a `ToolchainPlan` through this, one
/// step at a time; tests use a mock, so they never download or install anything.
protocol ToolchainInstalling: Sendable {
    /// What's installed now. Never throws: anything unreadable reads as missing.
    func detect() async -> ToolchainStatus

    /// Downloads `file` and verifies it (SHA-256, and for Apple's package its
    /// notarized Developer ID signature). Returns the local copy; throws
    /// `ToolchainError` when it doesn't verify, leaving nothing behind.
    func download(_ file: ToolDownload, progress: @escaping @Sendable (Double) -> Void) async throws -> URL

    /// `container system stop` with the given CLI.
    func stopSystem(cli: URL) async throws

    /// One administrator prompt for everything that writes to /usr/local.
    /// `containerPackage` and `composeBinary` are verified downloads.
    func runAdministratorInstall(
        _ actions: AdministratorActions,
        containerPackage: URL?,
        composeBinary: URL?
    ) async throws

    /// Runs `brew <arguments>`, streaming its output.
    func brew(_ arguments: [String], output: @escaping @Sendable (String) -> Void) async throws

    /// `container system start` with the given CLI, installing the recommended
    /// kernel without asking when `installKernel` is set.
    func startSystem(cli: URL, installKernel: Bool, output: @escaping @Sendable (String) -> Void) async throws

    /// Deletes the downloaded installers.
    func removeDownloads() async
}

enum ToolchainError: LocalizedError, Equatable {
    case downloadFailed(String)
    case checksumMismatch(file: String)
    case signatureRejected(file: String, details: String)
    case commandFailed(command: String, output: String)
    case containerNotInstalled

    var errorDescription: String? {
        switch self {
        case .downloadFailed(let message):
            "The download failed: \(message)"
        case .checksumMismatch(let file):
            "\(file) doesn't match the published file (SHA-256 differs), so it wasn't installed."
        case .signatureRejected(let file, let details):
            "\(file) isn't signed and notarized by Apple, so it wasn't installed. \(details)"
        case .commandFailed(let command, let output):
            "\(command) failed: \(Self.tail(output))"
        case .containerNotInstalled:
            "The container command couldn't be found after installing it."
        }
    }

    /// The last lines of a command's output, where the error usually is.
    static func tail(_ output: String, lines: Int = 8) -> String {
        let all = output.split(whereSeparator: \.isNewline).map(String.init)
        return all.suffix(lines).joined(separator: "\n")
    }
}

// MARK: - Pure helpers

enum ToolchainInstallSupport {

    /// Where a copy of a tool came from, by its path. `resolvedPath` is the path with
    /// symlinks resolved (Homebrew links `/opt/homebrew/bin` into its Cellar).
    static func source(
        path: String,
        resolvedPath: String,
        isCompose: Bool,
        applePackageInstalled: Bool
    ) -> ToolSource {
        if path.hasPrefix("/opt/homebrew/") || resolvedPath.hasPrefix("/opt/homebrew/") {
            return .homebrew
        }
        if isCompose {
            return path == ToolchainRequirements.composeInstallPath && resolvedPath == path ? .releaseBinary : .other
        }
        return path == "/usr/local/bin/container" && applePackageInstalled ? .applePackage : .other
    }

    /// Whether `pkgutil --check-signature` output says the package is signed with a
    /// Developer ID Installer certificate of `teamID` and notarized.
    static func isTrustedApplePackage(signatureOutput output: String, teamID: String) -> Bool {
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let signed = lines.contains { $0.hasPrefix("Status: signed by a developer certificate issued by Apple") }
        let notarized = lines.contains { $0.hasPrefix("Notarization: trusted by the Apple notary service") }
        // The leaf certificate is the first in the chain.
        let leaf = lines.first { $0.hasPrefix("1. ") } ?? ""
        let ownedByTeam = leaf.contains("Developer ID Installer:") && leaf.hasSuffix("(\(teamID))")
        return signed && notarized && ownedByTeam
    }

    /// The shell script the administrator step runs. Files are copied into a folder
    /// only root can write and checked against the pinned SHA-256 there again, so
    /// nothing can swap them between the app's checks and the install.
    static func administratorScript(
        _ actions: AdministratorActions,
        containerPackage: URL?,
        composeBinary: URL?
    ) -> String {
        let q = ContainerSystemCLI.shellQuoted
        var lines = [
            "set -eu",
            #"work=$(/usr/bin/mktemp -d /private/tmp/container-app-setup.XXXXXX)"#,
            #"trap '/bin/rm -rf "$work"' EXIT"#,
        ]
        func copyAndVerify(_ source: URL, as name: String, sha256: String) {
            lines.append(#"/bin/cp \#(q(source.path(percentEncoded: false))) "$work/\#(name)""#)
            lines.append(#"/usr/bin/printf '%s  %s\n' \#(q(sha256)) "$work/\#(name)" | /usr/bin/shasum -a 256 -c -s"#)
        }
        if actions.installContainerPackage, let containerPackage {
            copyAndVerify(containerPackage, as: "container.pkg", sha256: ToolchainRequirements.container.download.sha256)
            lines.append(#"/usr/sbin/installer -pkg "$work/container.pkg" -target /"#)
        }
        if actions.installComposeBinary, let composeBinary {
            let destination = q(ToolchainRequirements.composeInstallPath)
            copyAndVerify(composeBinary, as: "container-compose", sha256: ToolchainRequirements.compose.download.sha256)
            lines.append("/bin/mkdir -p /usr/local/bin")
            lines.append(#"/usr/bin/install -m 0755 -o root -g wheel "$work/container-compose" \#(destination)"#)
        }
        return lines.joined(separator: "\n")
    }

    /// Lowercase hex SHA-256 of a file, read in chunks.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `brew`'s environment: a Finder-launched app has a minimal `PATH`.
    static func brewEnvironment(base: [String: String]) -> [String: String] {
        var environment = base
        environment["PATH"] = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["HOMEBREW_NO_ENV_HINTS"] = "1"
        environment["HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK"] = "1"
        return environment
    }
}

// MARK: - Downloads

protocol FileDownloading: Sendable {
    /// Downloads `url` to `destination`, reporting progress from 0 to 1.
    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

/// Downloads with a `URLSession` download task, so a large file goes straight to disk.
struct URLSessionFileDownloader: FileDownloading {
    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                delegate.continuation = continuation
                session.downloadTask(with: url).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let destination: URL
        let progress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var _continuation: CheckedContinuation<Void, any Error>?
        private var finishedFile = false

        var continuation: CheckedContinuation<Void, any Error>? {
            get { lock.withLock { _continuation } }
            set { lock.withLock { _continuation = newValue } }
        }

        init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
            self.destination = destination
            self.progress = progress
        }

        private func resume(_ result: Result<Void, any Error>) {
            let continuation = lock.withLock {
                let current = _continuation
                _continuation = nil
                return current
            }
            continuation?.resume(with: result)
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let response = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) {
                resume(.failure(ToolchainError.downloadFailed("HTTP \(response.statusCode)")))
                return
            }
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                lock.withLock { finishedFile = true }
            } catch {
                resume(.failure(error))
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error {
                resume(.failure(ToolchainError.downloadFailed(error.localizedDescription)))
            } else if lock.withLock({ finishedFile }) {
                resume(.success(()))
            } else {
                resume(.failure(ToolchainError.downloadFailed("No file was received.")))
            }
        }
    }
}

// MARK: - Real installer

/// The real `ToolchainInstalling`: finds the tools like the rest of the app does,
/// downloads into the app's Caches folder, installs through Homebrew or one
/// administrator prompt.
final class SystemToolchainInstaller: ToolchainInstalling {
    private let runner: any ProcessRunning
    private let downloader: any FileDownloading
    private let systemCLI: ContainerSystemCLI
    private let composeRuntime: ContainerComposeCLIRuntime
    private let runningContainers: @Sendable () async -> [String]
    private let brewURL = URL(filePath: "/opt/homebrew/bin/brew")

    init(
        runner: any ProcessRunning = ProcessRunner(),
        downloader: any FileDownloading = URLSessionFileDownloader(),
        systemCLI: ContainerSystemCLI = ContainerSystemCLI(),
        composeRuntime: ContainerComposeCLIRuntime = ContainerComposeCLIRuntime(),
        runningContainers: @escaping @Sendable () async -> [String]
    ) {
        self.runner = runner
        self.downloader = downloader
        self.systemCLI = systemCLI
        self.composeRuntime = composeRuntime
        self.runningContainers = runningContainers
    }

    // MARK: Detection

    func detect() async -> ToolchainStatus {
        var status = ToolchainStatus()
        let fm = FileManager.default
        let applePackage = await applePackageInstalled()

        func tool(_ url: URL, isCompose: Bool, version: String?) -> InstalledTool {
            InstalledTool(
                url: url,
                version: version,
                source: ToolchainInstallSupport.source(
                    path: url.path(percentEncoded: false),
                    resolvedPath: url.resolvingSymlinksInPath().path(percentEncoded: false),
                    isCompose: isCompose,
                    applePackageInstalled: applePackage
                )
            )
        }

        // `container`: the copy the app drives.
        if let inUse = try? await systemCLI.resolvedBinaryURL() {
            status.container = tool(inUse, isCompose: false, version: await systemCLI.version(of: inUse))
        }

        if let compose = try? await composeRuntime.resolvedBinaryURL() {
            let version = await composeRuntime.version().flatMap(VersionParsing.version(fromVersionOutput:))
            status.compose = tool(compose, isCompose: true, version: version)
        }

        status.homebrew = fm.isExecutableFile(atPath: brewURL.path) ? brewURL : nil
        status.systemRunning = await ContainerSystemCLI.pingInstallRoot() != nil
        status.hasKernel = fm.fileExists(atPath: Self.defaultKernelPath)
        if status.systemRunning {
            status.runningContainers = await runningContainers()
        }
        return status
    }

    /// The default kernel `container system start` looks for (a symlink to the file).
    static var defaultKernelPath: String {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(filePath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return support.appending(path: "com.apple.container/kernels/default.kernel-arm64").path(percentEncoded: false)
    }

    private func applePackageInstalled() async -> Bool {
        let result = try? await runner.run(
            executableURL: URL(filePath: "/usr/sbin/pkgutil"),
            arguments: ["--pkg-info", ToolchainRequirements.applePackageID],
            environment: nil
        )
        return result?.exitCode == 0
    }

    // MARK: Downloads

    func download(_ file: ToolDownload, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let folder = try Self.downloadsFolder()
        let destination = folder.appending(path: file.url.lastPathComponent)
        try await downloader.download(file.url, to: destination, progress: progress)
        do {
            try await verify(destination, as: file)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    /// `~/Library/Caches/<bundle id>/Setup`; emptied once the setup finishes.
    static func downloadsFolder() throws -> URL {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = caches
            .appending(path: Bundle.main.bundleIdentifier ?? "com.opensoutheners.ContainerApp")
            .appending(path: "Setup")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Removes downloaded installers once they're installed.
    func removeDownloads() async {
        if let folder = try? Self.downloadsFolder() { try? FileManager.default.removeItem(at: folder) }
    }

    private func verify(_ local: URL, as file: ToolDownload) async throws {
        let name = file.url.lastPathComponent
        let digest = try ToolchainInstallSupport.sha256(of: local)
        guard digest == file.sha256 else { throw ToolchainError.checksumMismatch(file: name) }
        guard file.kind == .applePackage else { return }

        let signature = try await runner.run(
            executableURL: URL(filePath: "/usr/sbin/pkgutil"),
            arguments: ["--check-signature", local.path(percentEncoded: false)],
            environment: nil
        )
        guard signature.exitCode == 0, ToolchainInstallSupport.isTrustedApplePackage(
            signatureOutput: signature.stdout, teamID: ToolchainRequirements.appleInstallerTeamID
        ) else {
            throw ToolchainError.signatureRejected(file: name, details: ToolchainError.tail(signature.stdout + signature.stderr, lines: 4))
        }
        // Gatekeeper's own verdict on installing it.
        let assessment = try await runner.run(
            executableURL: URL(filePath: "/usr/sbin/spctl"),
            arguments: ["--assess", "--type", "install", local.path(percentEncoded: false)],
            environment: nil
        )
        guard assessment.exitCode == 0 else {
            throw ToolchainError.signatureRejected(file: name, details: ToolchainError.tail(assessment.stderr, lines: 4))
        }
    }

    // MARK: Installing

    func stopSystem(cli: URL) async throws {
        try await check(runner.run(executableURL: cli, arguments: ["system", "stop"], environment: nil),
                        command: "container system stop")
    }

    func runAdministratorInstall(_ actions: AdministratorActions, containerPackage: URL?, composeBinary: URL?) async throws {
        guard !actions.isEmpty else { return }
        let script = ToolchainInstallSupport.administratorScript(
            actions, containerPackage: containerPackage, composeBinary: composeBinary
        )
        try await ContainerSystemCLI.runShellAsAdministrator(script, runner: runner)
    }

    func brew(_ arguments: [String], output: @escaping @Sendable (String) -> Void) async throws {
        let result = try await runner.run(
            executableURL: brewURL,
            arguments: arguments,
            environment: ToolchainInstallSupport.brewEnvironment(base: ProcessInfo.processInfo.environment),
            currentDirectoryURL: FileManager.default.homeDirectoryForCurrentUser,
            outputHandler: output
        )
        try check(result, command: (["brew"] + arguments).joined(separator: " "))
    }

    func startSystem(cli: URL, installKernel: Bool, output: @escaping @Sendable (String) -> Void) async throws {
        var arguments = ["system", "start"]
        if installKernel { arguments.append("--enable-kernel-install") }
        let result = try await runner.run(
            executableURL: cli,
            arguments: arguments,
            environment: nil,
            currentDirectoryURL: nil,
            outputHandler: output
        )
        try check(result, command: "container system start")
    }

    private func check(_ result: ProcessResult, command: String) throws {
        guard result.exitCode != 0 else { return }
        let output = [result.stderr, result.stdout].filter { !$0.isEmpty }.joined(separator: "\n")
        throw ToolchainError.commandFailed(
            command: command,
            output: String.filteringSystemNoise(String.strippingANSIEscapes(output))
        )
    }
}
