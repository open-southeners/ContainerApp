import ContainerAPIClient
import Foundation

// MARK: - ContainerSystemCLI

/// Starts and stops the container system by shelling out to the Apple `container`
/// CLI.  Everything else goes through `ContainerAPIRuntime`; this stays on the CLI
/// because `container system start` registers the installed `container-apiserver`
/// with launchd — installation management rather than an API call.
/// All interaction is non-interactive: `ProcessRunner` sets `/dev/null` as stdin
/// so prompts fail immediately rather than hanging.
///
/// Binary discovery order (first hit wins, result cached per UserDefaults key):
///   1. UserDefaults `containerCLIPath` (trimmed, non-empty, must be executable)
///   2. `executableOverride` supplied at init time
///   3. Of the copies in `/usr/local/bin`, `/opt/homebrew/bin` and `which -a container`:
///      the one next to the running apiserver (its install root's `bin/container`),
///      else the newest. A Mac can have both Apple's package in /usr/local and the
///      Homebrew formula; whichever launchd runs is the one to drive.
///
/// The cache is keyed by the UserDefaults override and the running install root, so
/// editing the Settings pane or starting another install re-runs discovery.
/// A UserDefaults path that is missing or not executable falls through silently
/// to the rest of the chain.
///
/// If none of the above resolves, every method throws
/// `ContainerRuntimeError.cliNotFound`.
final class ContainerSystemCLI: Sendable {

    // MARK: Stored properties

    private let runner: any ProcessRunning
    private let executableOverride: URL?
    private let cache = BinaryCache()
    /// The install root of the apiserver launchd runs, nil when none runs.
    private let runningInstallRoot: @Sendable () async -> URL?

    // MARK: Init

    init(
        runner: any ProcessRunning = ProcessRunner(),
        executableOverride: URL? = nil,
        runningInstallRoot: @escaping @Sendable () async -> URL? = ContainerSystemCLI.pingInstallRoot
    ) {
        self.runner = runner
        self.executableOverride = executableOverride
        self.runningInstallRoot = runningInstallRoot
    }

    /// Asks the running apiserver where it's installed (`paths.installRoot` in
    /// `container system status`); nil when it doesn't answer.
    @Sendable static func pingInstallRoot() async -> URL? {
        try? await ClientHealthCheck.ping(timeout: .seconds(2)).installRoot
    }

    // MARK: - Binary discovery

    /// Returns the resolved binary URL, consulting the cache first.
    /// Throws `ContainerRuntimeError.cliNotFound` when all candidates fail.
    ///
    /// Discovery order (first hit wins):
    ///   1. UserDefaults `containerCLIPath` (trimmed, non-empty, must be executable)
    ///   2. `executableOverride` supplied at init time
    ///   3. Of the copies in `/usr/local/bin`, `/opt/homebrew/bin` and `which -a`:
    ///      the one next to the running apiserver, else the newest.
    ///
    /// The cache is keyed by the UserDefaults override and the running apiserver's
    /// install root, so editing the setting or starting another install re-runs it.
    /// UserDefaults is thread-safe to read from any isolation context.
    func resolvedBinaryURL() async throws -> URL {
        // Read the UserDefaults override on every call (cheap, thread-safe).
        // Trim whitespace so an accidental trailing newline is ignored.
        let udRaw = UserDefaults.standard.string(forKey: "containerCLIPath") ?? ""
        let udOverride: String? = {
            let trimmed = udRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }()

        let fm = FileManager.default

        // 1. UserDefaults override — must exist and be executable; otherwise fall through.
        if let udPath = udOverride {
            let udURL = URL(fileURLWithPath: udPath)
            if fm.isExecutableFile(atPath: udURL.path) {
                await cache.set(udURL, forKey: Self.cacheKey(override: udOverride, runningRoot: nil))
                return udURL
            }
            // Non-executable override: fall through to standard discovery below
            // (cache miss stays; next refresh will retry).
        }

        // 2. Explicit init-time override (trusts the caller; skip existence check).
        if let override = executableOverride {
            await cache.set(override, forKey: Self.cacheKey(override: udOverride, runningRoot: nil))
            return override
        }

        // 3–5. Every copy on the usual paths and `PATH`: the one the running
        // apiserver belongs to, else the newest (an old Apple package left in
        // /usr/local next to a newer Homebrew install must not win).
        let runningRoot = await runningInstallRoot()
        let key = Self.cacheKey(override: udOverride, runningRoot: runningRoot)
        if let cached = await cache.get(forKey: key), fm.isExecutableFile(atPath: cached.path) {
            return cached
        }
        let candidates = await installedCopies()
        var withVersions: [InstalledCopyChooser.Candidate] = []
        for url in candidates {
            // Versions matter only when there's a choice to make.
            let version = candidates.count > 1 ? await version(of: url) : nil
            withVersions.append(.init(url: url, version: version))
        }
        if let chosen = InstalledCopyChooser.chooseContainer(
            candidates: withVersions,
            runningInstallRoot: runningRoot,
            isExecutable: { fm.isExecutableFile(atPath: $0.path) }
        ) {
            await cache.set(chosen, forKey: key)
            return chosen
        }

        throw ContainerRuntimeError.cliNotFound
    }

    /// Every `container` binary on the well-known paths and `PATH`, once each
    /// (`/opt/homebrew/bin/container` and `which`'s answer are often the same file).
    func installedCopies() async -> [URL] {
        var found: [URL] = []
        var seen: Set<String> = []
        func add(_ url: URL) {
            guard FileManager.default.isExecutableFile(atPath: url.path) else { return }
            let real = url.resolvingSymlinksInPath().path
            guard seen.insert(real).inserted else { return }
            found.append(url)
        }
        add(URL(fileURLWithPath: "/usr/local/bin/container"))
        add(URL(fileURLWithPath: "/opt/homebrew/bin/container"))
        // A failing `which` only loses the PATH copies, never the well-known ones.
        if let which = try? await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/which"),
            arguments: ["-a", "container"],
            environment: nil
        ), which.exitCode == 0 {
            for line in which.stdout.split(whereSeparator: \.isNewline) {
                let path = line.trimmingCharacters(in: .whitespaces)
                if !path.isEmpty { add(URL(fileURLWithPath: path)) }
            }
        }
        return found
    }

    /// `container --version` of one particular copy.
    func version(of binary: URL) async -> String? {
        guard let result = try? await runner.run(executableURL: binary, arguments: ["--version"], environment: nil),
              result.exitCode == 0
        else { return nil }
        return VersionParsing.version(fromVersionOutput: result.stdout)
    }

    nonisolated static func cacheKey(override: String?, runningRoot: URL?) -> String {
        "\(override ?? "")|\(runningRoot?.standardizedFileURL.path ?? "")"
    }

    // MARK: - Internal helpers

    /// Runs the `container` binary with the given arguments and returns the raw result.
    private func run(_ arguments: [String]) async throws -> ProcessResult {
        let binaryURL = try await resolvedBinaryURL()
        return try await runner.run(
            executableURL: binaryURL,
            arguments: arguments,
            environment: nil
        )
    }

    /// Calls `run(_:)` and maps a non-zero exit code to the appropriate
    /// `ContainerRuntimeError`.
    @discardableResult
    private func runChecked(_ arguments: [String]) async throws -> ProcessResult {
        let result = try await run(arguments)
        guard result.exitCode != 0 else { return result }

        // Use stderr as the primary diagnostic; fall back to stdout.
        let combined = result.stderr.isEmpty ? result.stdout : result.stderr
        let trimmed  = combined.trimmingCharacters(in: .whitespacesAndNewlines)

        // XPC / apiserver connectivity errors.
        if trimmed.contains("XPC connection error") || trimmed.contains("container system start") {
            throw ContainerRuntimeError.systemNotRunning
        }

        // Generic failure: prefer stderr, fall back to stdout.
        throw ContainerRuntimeError.commandFailed(
            exitCode: result.exitCode,
            stderr: trimmed
        )
    }

    // MARK: - Version

    /// The CLI's version from `container --version`, or nil when it isn't installed
    /// or doesn't answer.
    func cliVersion() async -> String? {
        guard let result = try? await run(["--version"]), result.exitCode == 0 else { return nil }
        return VersionParsing.version(fromVersionOutput: result.stdout)
    }

    // MARK: - System lifecycle

    /// `container system start`
    ///
    /// The CLI prompts interactively when no kernel is installed.  Because our
    /// stdin is always `/dev/null` the prompt fails with "failed to read user
    /// input".  We catch that and surface a clear message directing the user to
    /// run `container system kernel set --recommended` once to install a kernel.
    /// (A Settings affordance is deferred to Phase 4.)
    func startSystem() async throws {
        let result = try await run(["system", "start"])
        guard result.exitCode != 0 else { return }

        let combined = result.stderr.isEmpty ? result.stdout : result.stderr
        let trimmed  = combined.trimmingCharacters(in: .whitespacesAndNewlines)

        // Known limitation: first-ever start requires an interactive kernel prompt.
        // Non-interactive stdin causes "failed to read user input".
        // Only these verified phrases indicate the kernel-not-configured scenario;
        // other errors fall through to the generic commandFailed mapping below.
        let lower = trimmed.lowercased()
        if lower.contains("failed to read user input")
            || lower.contains("no default kernel configured")
        {
            throw ContainerRuntimeError.commandFailed(
                exitCode: result.exitCode,
                stderr: "A kernel is required before starting the system. "
                    + "Run: container system kernel set --recommended"
            )
        }

        // XPC / apiserver connectivity errors.
        if trimmed.contains("XPC connection error") || trimmed.contains("container system start") {
            throw ContainerRuntimeError.systemNotRunning
        }

        throw ContainerRuntimeError.commandFailed(
            exitCode: result.exitCode,
            stderr: trimmed
        )
    }

    /// `container system stop`
    func stopSystem() async throws {
        try await runChecked(["system", "stop"])
    }

    // MARK: - Administrator commands

    /// Runs `container <arguments>` as an administrator through `osascript`'s
    /// `do shell script … with administrator privileges`, so macOS asks for the
    /// password. The command line travels as an argument rather than inside the
    /// script, and each part is single-quoted for the shell; callers still pass only
    /// validated values. Throws `CancellationError` when the user cancels the prompt.
    func runAsAdministrator(_ arguments: [String]) async throws {
        let binaryURL = try await resolvedBinaryURL()
        let command = ([binaryURL.path(percentEncoded: false)] + arguments)
            .map(Self.shellQuoted)
            .joined(separator: " ")
        try await Self.runShellAsAdministrator(command, runner: runner)
    }

    /// Runs a shell command line as an administrator (macOS asks for the password).
    /// The line travels as an argument to the AppleScript, not inside it; quote every
    /// value in it with `shellQuoted`. Throws `CancellationError` when the user
    /// cancels the prompt.
    static func runShellAsAdministrator(_ command: String, runner: any ProcessRunning) async throws {
        let result = try await runner.run(
            executableURL: URL(filePath: "/usr/bin/osascript"),
            arguments: [
                "-e", "on run argv",
                "-e", "do shell script (item 1 of argv) with administrator privileges",
                "-e", "end run",
                command,
            ],
            environment: nil
        )
        guard result.exitCode != 0 else { return }
        let message = (result.stderr.isEmpty ? result.stdout : result.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // "User canceled. (-128)"
        if message.contains("(-128)") { throw CancellationError() }
        throw ContainerRuntimeError.commandFailed(exitCode: result.exitCode, stderr: Self.cleanOSAScriptError(message))
    }

    /// `'…'` with any `'` inside closed, escaped and reopened.
    nonisolated static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// osascript reports "0:93: execution error: <message> (1)": keep the message.
    nonisolated static func cleanOSAScriptError(_ text: String) -> String {
        guard let range = text.range(of: "execution error: ") else { return text }
        var message = String(text[range.upperBound...])
        if let code = message.range(of: #" \(-?\d+\)$"#, options: .regularExpression) {
            message.removeSubrange(code)
        }
        return message
    }
}
