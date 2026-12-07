import Foundation

/// Decides which items dropped on the dashboard window register as compose projects.
///
/// A dropped YAML file counts when it parses as a compose file (`ComposeFileParser`), whatever
/// its name, so `compose.dev.yaml` or `stack.yml` work too. A dropped folder counts when it holds
/// one of the default compose file names, picked in `container-compose`'s order. Reads the disk,
/// so call it off the main actor.
enum ComposeDropResolver {

    /// The file names a folder is searched for, in `docker compose`'s order of preference.
    static let defaultFileNames = [
        "compose.yaml",
        "compose.yml",
        "docker-compose.yaml",
        "docker-compose.yml",
    ]

    /// Why one dropped item was not registered; carries its file or folder name for the message.
    enum Rejection: Error, Equatable, Sendable {
        /// A file without a `.yaml`/`.yml` extension.
        case notYAML(String)
        /// A YAML file with no `services:` or that doesn't parse.
        case notCompose(String)
        /// A folder without any of `defaultFileNames`.
        case noComposeFile(String)
        /// Missing, or couldn't be read.
        case unreadable(String)
    }

    struct Outcome: Equatable, Sendable {
        /// Compose files to register, in drop order, without duplicates.
        var accepted: [URL] = []
        var rejected: [Rejection] = []
    }

    static func resolve(_ urls: [URL]) -> Outcome {
        var outcome = Outcome()
        var seen = Set<String>()
        for url in urls {
            switch resolveItem(url) {
            case .success(let file):
                if seen.insert(file.standardizedFileURL.path).inserted {
                    outcome.accepted.append(file)
                }
            case .failure(let rejection):
                outcome.rejected.append(rejection)
            }
        }
        return outcome
    }

    private static func resolveItem(_ url: URL) -> Result<URL, Rejection> {
        let name = url.lastPathComponent
        var isDirectory: ObjCBool = false
        // `fileExists` follows symlinks, so a link to a folder counts as a folder.
        guard url.isFileURL,
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
        else { return .failure(.unreadable(name)) }

        if isDirectory.boolValue {
            for fileName in defaultFileNames {
                let candidate = url.appending(path: fileName, directoryHint: .notDirectory)
                if FileManager.default.isReadableFile(atPath: candidate.path(percentEncoded: false)) {
                    return validate(candidate)
                }
            }
            return .failure(.noComposeFile(name))
        }

        guard ["yaml", "yml"].contains(url.pathExtension.lowercased()) else {
            return .failure(.notYAML(name))
        }
        return validate(url)
    }

    private static func validate(_ file: URL) -> Result<URL, Rejection> {
        let name = file.lastPathComponent
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            return .failure(.unreadable(name))
        }
        guard (try? ComposeFileParser.parse(text: text, fileURL: file)) != nil else {
            return .failure(.notCompose(name))
        }
        return .success(file)
    }

    /// The notice to show for what was rejected, or nil when everything was accepted.
    static func message(for outcome: Outcome) -> String? {
        guard let first = outcome.rejected.first else { return nil }
        if outcome.rejected.count > 1 {
            let added = outcome.accepted.isEmpty ? "" : " The others were added."
            return "\(outcome.rejected.count) dropped items aren't compose files.\(added)"
        }
        let reason = switch first {
        case .notYAML(let name):
            "“\(name)” isn't a compose file. Drop a compose.yaml or the folder that holds it."
        case .notCompose(let name):
            "“\(name)” isn't a compose file: it has no services or isn't valid YAML."
        case .noComposeFile(let name):
            "“\(name)” has no compose.yaml, compose.yml, docker-compose.yaml or docker-compose.yml."
        case .unreadable(let name):
            "Couldn't read “\(name)”."
        }
        return outcome.accepted.isEmpty ? reason : reason + " The others were added."
    }
}
