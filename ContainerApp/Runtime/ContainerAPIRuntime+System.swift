import ContainerAPIClient
import ContainerResource
import Containerization
import Foundation

// MARK: - The System page

extension ContainerAPIRuntime {

    /// The running system's services, folders, default kernel and properties, like
    /// `container system status`, `container system kernel` and `container system
    /// property list` together.
    func systemInfo() async throws -> ContainerSystemInfo {
        try await request {
            let health = try await ClientHealthCheck.ping(timeout: .seconds(10))
            let config = try await systemConfig()
            var info = ContainerSystemInfo(
                servicesVersion: health.apiServerVersion,
                servicesCommit: health.apiServerCommit,
                servicesBuild: health.apiServerBuild,
                appRoot: health.appRoot,
                installRoot: health.installRoot,
                properties: (try? Output.renderTOML(config)) ?? ""
            )
            if let kernel = try? await ClientKernel.getDefaultKernel(for: .current) {
                // The default kernel is a symlink to the versioned file.
                let file = kernel.path.resolvingSymlinksInPath()
                info.kernelFile = file
                info.kernelVersion = VersionParsing.kernelVersion(fromFileName: file.lastPathComponent)
                info.kernelArguments = kernel.commandLine.kernelArgs
            }
            return info
        }
    }

    /// The container services' own log, like `container system logs --last <window>`:
    /// the unified log's `com.apple.container` entries. Works while the system is stopped.
    func systemLogs(last window: SystemLogWindow) async throws -> [SystemLogEntry] {
        let result = try await ProcessRunner().run(
            executableURL: URL(filePath: "/usr/bin/log"),
            arguments: [
                "show", "--style", "ndjson", "--info", "--last", window.rawValue,
                "--predicate", "subsystem = 'com.apple.container'",
            ],
            environment: nil
        )
        guard result.exitCode == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ContainerRuntimeError.requestFailed(
                message: message.isEmpty ? "The system log couldn't be read." : message)
        }
        return SystemLogParser.parse(result.stdout)
    }
}
