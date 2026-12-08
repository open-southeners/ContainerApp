import Foundation

/// Sorts files and folders handed to Container (dropped on the window or Dock icon,
/// opened from Finder, sent by a service or a Shortcuts action) into compose projects to
/// register and Dockerfiles to build.
///
/// A YAML file counts as a compose file when it parses as one (`ComposeFileParser`),
/// whatever its name, so `compose.dev.yaml` or `stack.yml` work too. A Dockerfile is
/// recognised by name (`DockerfileName`). A folder counts as a compose project when it
/// holds one of the default compose file names, picked in `container-compose`'s order,
/// and otherwise as a build context when it holds a `Dockerfile` or `Containerfile`.
/// Reads the disk, so call it off the main actor.
enum FileDropResolver {

    /// The file names a folder is searched for, in `docker compose`'s order of preference.
    static let defaultFileNames = [
        "compose.yaml",
        "compose.yml",
        "docker-compose.yaml",
        "docker-compose.yml",
    ]

    /// Why one item was not used; carries its file or folder name for the message.
    enum Rejection: Error, Equatable, Sendable {
        /// A file of a kind not looked for (not YAML, not a Dockerfile).
        case unsupported(String)
        /// A YAML file with no `services:` or that doesn't parse.
        case notCompose(String)
        /// A folder without a compose file or Dockerfile (of the kinds looked for).
        case emptyFolder(String)
        /// Missing, or couldn't be read.
        case unreadable(String)
    }

    /// What to look for.
    struct Kinds: OptionSet, Hashable, Sendable {
        let rawValue: Int
        /// Compose files, and folders holding one.
        static let compose = Kinds(rawValue: 1 << 0)
        /// Dockerfiles, and folders holding a `Dockerfile` or `Containerfile`.
        static let dockerfiles = Kinds(rawValue: 1 << 1)
        static let all: Kinds = [.compose, .dockerfiles]
    }

    struct Outcome: Equatable, Sendable {
        /// Compose files to register, in drop order, without duplicates.
        var accepted: [URL] = []
        /// Dockerfiles to build, in drop order, without duplicates. Only the first opens
        /// the Build Image sheet.
        var dockerfiles: [URL] = []
        var rejected: [Rejection] = []
        /// What was looked for, which changes the wording of `message`.
        var kinds: Kinds = .all
    }

    private enum Item {
        case compose(URL)
        case dockerfile(URL)
    }

    static func resolve(_ urls: [URL], kinds: Kinds = .all) -> Outcome {
        var outcome = Outcome(kinds: kinds)
        var seen = Set<String>()
        for url in urls {
            switch resolveItem(url, kinds: kinds) {
            case .success(.compose(let file)):
                if seen.insert(file.standardizedFileURL.path).inserted {
                    outcome.accepted.append(file)
                }
            case .success(.dockerfile(let file)):
                if seen.insert(file.standardizedFileURL.path).inserted {
                    outcome.dockerfiles.append(file)
                }
            case .failure(let rejection):
                outcome.rejected.append(rejection)
            }
        }
        return outcome
    }

    private static func resolveItem(_ url: URL, kinds: Kinds) -> Result<Item, Rejection> {
        let name = url.lastPathComponent
        var isDirectory: ObjCBool = false
        // `fileExists` follows symlinks, so a link to a folder counts as a folder.
        guard url.isFileURL,
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
        else { return .failure(.unreadable(name)) }

        if isDirectory.boolValue {
            for fileName in defaultFileNames where kinds.contains(.compose) {
                let candidate = url.appending(path: fileName, directoryHint: .notDirectory)
                if FileManager.default.isReadableFile(atPath: candidate.path(percentEncoded: false)) {
                    return validate(candidate).map(Item.compose)
                }
            }
            if kinds.contains(.dockerfiles), let dockerfile = DockerfileName.defaultFile(in: url) {
                return .success(.dockerfile(dockerfile))
            }
            return .failure(.emptyFolder(name))
        }

        if kinds.contains(.dockerfiles), DockerfileName.matches(name) {
            guard FileManager.default.isReadableFile(atPath: url.path(percentEncoded: false)) else {
                return .failure(.unreadable(name))
            }
            return .success(.dockerfile(url))
        }
        guard kinds.contains(.compose), ["yaml", "yml"].contains(url.pathExtension.lowercased()) else {
            return .failure(.unsupported(name))
        }
        return validate(url).map(Item.compose)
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

    /// The notice to show for what was rejected, and for Dockerfiles beyond the first,
    /// or nil when everything was used.
    static func message(for outcome: Outcome) -> String? {
        let usedAny = !outcome.accepted.isEmpty || !outcome.dockerfiles.isEmpty
        let others = usedAny ? " The others were used." : ""
        let extraDockerfiles = outcome.dockerfiles.count > 1
            ? "Only “\(outcome.dockerfiles[0].lastPathComponent)” opens: build one Dockerfile at a time."
            : nil
        guard let first = outcome.rejected.first else { return extraDockerfiles }
        let kinds = switch outcome.kinds {
        case .compose: "compose files"
        case .dockerfiles: "Dockerfiles"
        default: "compose files or Dockerfiles"
        }
        let reason: String
        if outcome.rejected.count > 1 {
            reason = "\(outcome.rejected.count) dropped items aren't \(kinds).\(others)"
        } else {
            let text = switch first {
            case .unsupported(let name):
                switch outcome.kinds {
                case .compose: "“\(name)” isn't a compose file. Drop a compose.yaml or the folder that holds it."
                case .dockerfiles: "“\(name)” isn't a Dockerfile or Containerfile."
                default: "“\(name)” isn't a compose file or Dockerfile."
                }
            case .notCompose(let name):
                "“\(name)” isn't a compose file: it has no services or isn't valid YAML."
            case .emptyFolder(let name):
                switch outcome.kinds {
                case .compose: "“\(name)” has no compose.yaml, compose.yml, docker-compose.yaml or docker-compose.yml."
                case .dockerfiles: "“\(name)” has no Dockerfile or Containerfile."
                default: "“\(name)” has no compose file, Dockerfile or Containerfile."
                }
            case .unreadable(let name):
                "Couldn't read “\(name)”."
            }
            reason = text + others
        }
        return [reason, extraDockerfiles].compactMap(\.self).joined(separator: " ")
    }
}
