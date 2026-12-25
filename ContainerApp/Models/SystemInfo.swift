import Foundation

/// What the System page shows about the running container system: its services,
/// where it keeps its files, the kernel containers boot, and its properties.
struct ContainerSystemInfo: Sendable, Equatable {
    var servicesVersion: String
    var servicesCommit: String
    /// `release` or `debug`.
    var servicesBuild: String
    /// Where containers, images and volumes live.
    var appRoot: URL
    /// Where the `container` installation is.
    var installRoot: URL
    /// The default kernel's file (the symlink resolved), when one is installed.
    var kernelFile: URL?
    /// e.g. `6.18.15-186`, from the kernel's file name.
    var kernelVersion: String?
    /// The arguments containers' kernels boot with, before any `--kernel-arg`.
    var kernelArguments: [String] = []
    /// The running system's properties as `container system property list` prints them (TOML).
    var properties: String
}

/// One line of the container system's own log (`container system logs`).
struct SystemLogEntry: Identifiable, Sendable, Equatable {
    var id: Int
    var date: Date?
    /// `Default`, `Info`, `Debug`, `Error` or `Fault`.
    var level: String
    /// The service that logged it, e.g. `container-apiserver`.
    var process: String
    var category: String
    var message: String

    var isError: Bool { level == "Error" || level == "Fault" }

    /// A client hanging up, which the services often log as an error although the request
    /// was answered: `XPCServer` marks a request answered only after sending the reply, so a
    /// client that closes right away beats it. An *interrupted* connection isn't one of these.
    var isClosedConnection: Bool {
        message == "xpc client handler connection error [error=Connection invalid]"
    }
}

/// How far back the System page reads the log, as `container system logs --last`.
enum SystemLogWindow: String, CaseIterable, Sendable, Identifiable {
    case fiveMinutes = "5m"
    case oneHour = "1h"
    case oneDay = "1d"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fiveMinutes: "Last 5 minutes"
        case .oneHour: "Last hour"
        case .oneDay: "Last day"
        }
    }
}

/// Reads `log show --style ndjson` output into entries.
enum SystemLogParser {
    /// The most entries kept: a day's log can hold far more than a list shows usefully.
    /// Closed connections are counted apart, since they outnumber everything else and
    /// would push the entries worth reading out.
    static let entryLimit = 2_000

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return formatter
    }()

    /// Entries in order: the newest `entryLimit` closed connections and the newest
    /// `entryLimit` of everything else. Lines that aren't log events
    /// (the "Filtering the log data…" header, the closing summary) are skipped.
    static func parse(_ output: String) -> [SystemLogEntry] {
        var entries: [SystemLogEntry] = []
        for line in output.split(separator: "\n") where line.hasPrefix("{") {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let message = object["eventMessage"] as? String
            else { continue }
            let process = (object["processImagePath"] as? String).map { ($0 as NSString).lastPathComponent } ?? ""
            entries.append(SystemLogEntry(
                id: entries.count,
                date: (object["timestamp"] as? String).flatMap(dateFormatter.date(from:)),
                level: object["messageType"] as? String ?? "Default",
                process: process,
                category: object["category"] as? String ?? "",
                message: message
            ))
        }
        guard entries.count > entryLimit else { return entries }
        var closedConnections = 0
        var others = 0
        let newestFirst = entries.reversed().filter { entry in
            if entry.isClosedConnection {
                closedConnections += 1
                return closedConnections <= entryLimit
            }
            others += 1
            return others <= entryLimit
        }
        return newestFirst.reversed()
    }
}
