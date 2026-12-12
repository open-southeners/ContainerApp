import Foundation

// MARK: - Request

/// One image build, as `container build` takes it: what the Build Image sheet sends to
/// `ContainerRuntime.buildImage(_:output:)`.
struct ImageBuildRequest: Sendable, Hashable, Codable {
    /// The build context: the folder whose files `COPY` and `ADD` can reach.
    var contextDirectory: URL
    /// The Dockerfile (or Containerfile) to build; may live outside the context.
    var dockerfile: URL
    /// The name the image gets, e.g. `myapp:latest`.
    var tag: String
    /// More names for the same image (`-t` given again).
    var additionalTags: [String] = []
    /// e.g. `["linux/arm64"]`; empty builds for the default platform.
    var platforms: [String] = []
    /// `KEY=value` pairs for `ARG`s, as `--build-arg` takes them.
    var buildArgs: [String] = []
    /// `key=value` labels stored in the image (`--label`).
    var labels: [String] = []
    /// Secret id → the file whose contents `RUN --mount=type=secret,id=<id>` reads
    /// (`--secret id=<id>,src=<file>`). Never stored in the image.
    var secrets: [String: URL] = [:]
    /// The stage to stop at (`--target`); empty builds the last one.
    var target: String = ""
    /// Ignores cached layers (`--no-cache`).
    var noCache = false
    /// Pulls newer copies of the base images (`--pull`).
    var pull = false
    /// Forwards this Mac's SSH agent for `RUN --mount=type=ssh` (`--ssh default`).
    var forwardSSHAgent = false
}

/// What a build reports while it runs.
enum ImageBuildEvent: Sendable, Hashable {
    /// The app-side step, e.g. "Starting builder" or "Unpacking built image".
    case step(String)
    /// Raw output from BuildKit, terminal escape codes included (see `BuildOutputScreen`).
    case output(Data)
}

typealias ImageBuildEventHandler = @Sendable (ImageBuildEvent) -> Void

// MARK: - Dockerfile names

/// Recognises Dockerfiles by name, since they have no file type of their own:
/// `Dockerfile`, `Containerfile`, `Dockerfile.<anything>`, `Containerfile.<anything>`,
/// `<anything>.dockerfile` and `<anything>.containerfile`, in any letter case.
enum DockerfileName {
    /// The names a build context folder is searched for, in `container build`'s order.
    static let defaultFileNames = ["Dockerfile", "Containerfile"]

    static func matches(_ fileName: String) -> Bool {
        let name = fileName.lowercased()
        for base in ["dockerfile", "containerfile"] {
            if name == base { return true }
            if name.hasPrefix(base + "."), name.count > base.count + 1 { return true }
            if name.hasSuffix("." + base), name.count > base.count + 1 { return true }
        }
        return false
    }

    /// The `Dockerfile` (or else `Containerfile`) directly in `folder`, if there is one.
    static func defaultFile(in folder: URL) -> URL? {
        for name in defaultFileNames {
            let candidate = folder.appending(path: name, directoryHint: .notDirectory)
            if FileManager.default.isReadableFile(atPath: candidate.path(percentEncoded: false)) {
                return candidate
            }
        }
        return nil
    }
}

// MARK: - Dockerfile contents

/// What the Build Image sheet shows about a Dockerfile: its stages, the images they
/// start from and the `ARG`s it declares. A light reading, not a full parser: it joins
/// `\` continuations and skips comments.
struct DockerfileSummary: Sendable, Hashable {
    struct Stage: Sendable, Hashable {
        /// The image after `FROM`, e.g. `node:20-alpine`, or an earlier stage's name.
        var base: String
        /// The name after `AS`, if any; only named stages can be a `--target`.
        var name: String?
    }

    struct Argument: Sendable, Hashable {
        var name: String
        /// The default after `=`, quotes removed; nil when the Dockerfile gives none.
        var defaultValue: String?
    }

    var stages: [Stage] = []
    var arguments: [Argument] = []
    /// The Dockerfile's size; the builder refuses 16 KB or more (apple/container#735).
    var sizeBytes = 0

    /// Stage names `--target` accepts, in file order.
    var stageNames: [String] { stages.compactMap(\.name) }

    /// The images the build pulls: each stage's base that isn't an earlier stage, once.
    var baseImages: [String] {
        var seen = Set<String>()
        var stageNames = Set<String>()
        var result: [String] = []
        for stage in stages {
            let lowered = stage.base.lowercased()
            if !stageNames.contains(lowered), seen.insert(stage.base).inserted {
                result.append(stage.base)
            }
            if let name = stage.name { stageNames.insert(name.lowercased()) }
        }
        return result
    }

    func argument(named name: String) -> Argument? {
        arguments.first { $0.name == name }
    }

    static func parse(_ text: String) -> DockerfileSummary {
        var summary = DockerfileSummary(sizeBytes: text.utf8.count)
        var instructions: [String] = []
        var current = ""
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Comments (and parser directives) are skipped, inside continuations too.
            if line.hasPrefix("#") { continue }
            if line.hasSuffix("\\") {
                current += line.dropLast() + " "
                continue
            }
            current += line
            if !current.trimmingCharacters(in: .whitespaces).isEmpty { instructions.append(current) }
            current = ""
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { instructions.append(current) }

        for instruction in instructions {
            let words = words(in: instruction)
            guard let keyword = words.first?.lowercased() else { continue }
            let rest = words.dropFirst().filter { !$0.hasPrefix("--") }
            switch keyword {
            case "from":
                guard let base = rest.first else { continue }
                let parts = Array(rest)
                let name = parts.count >= 3 && parts[1].lowercased() == "as" ? parts[2] : nil
                summary.stages.append(Stage(base: base, name: name))
            case "arg":
                for word in rest {
                    let pieces = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    let name = String(pieces[0])
                    guard !name.isEmpty, summary.argument(named: name) == nil else { continue }
                    let value = pieces.count == 2 ? unquoted(String(pieces[1])) : nil
                    summary.arguments.append(Argument(name: name, defaultValue: value))
                }
            default:
                continue
            }
        }
        return summary
    }

    /// Splits on whitespace, keeping quoted runs (`A="x y"`) together.
    private static func words(in text: String) -> [String] {
        var result: [String] = []
        var word = ""
        var quote: Character?
        for character in text {
            if let open = quote {
                word.append(character)
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
                word.append(character)
            } else if character.isWhitespace {
                if !word.isEmpty { result.append(word); word = "" }
            } else {
                word.append(character)
            }
        }
        if !word.isEmpty { result.append(word) }
        return result
    }

    private static func unquoted(_ value: String) -> String {
        for quote in ["\"", "'"] where value.count >= 2 && value.hasPrefix(quote) && value.hasSuffix(quote) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }
}

// MARK: - Form

/// One row of a list field in the Build Image sheet: a build argument or label (`key`
/// and `value`), a secret (its id and file), or another name for the image (`key` only).
struct KeyValueEntry: Sendable, Hashable, Identifiable {
    var id = UUID()
    var key = ""
    var value = ""

    var isBlank: Bool {
        key.trimmingCharacters(in: .whitespaces).isEmpty && value.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// The Build Image sheet's fields, as typed. `request()` checks them and turns them into
/// an `ImageBuildRequest`.
struct ImageBuildDraft: Sendable, Hashable {
    static let arm64 = "linux/arm64"
    static let amd64 = "linux/amd64"

    var contextPath = ""
    /// Absolute, or relative to the build folder; empty uses the folder's Dockerfile.
    var dockerfilePath = ""
    var tag = ""
    /// More names for the image; only `key` is used.
    var otherTags: [KeyValueEntry] = []
    var buildForARM64 = true
    var buildForAMD64 = false
    /// A blank value keeps the Dockerfile's default (the argument isn't passed).
    var buildArgs: [KeyValueEntry] = []
    var labels: [KeyValueEntry] = []
    /// `key` is the secret's id, `value` the file's path.
    var secrets: [KeyValueEntry] = []
    var target = ""
    var noCache = false
    var pull = false
    var forwardSSHAgent = false

    init() {}

    /// Filled in for `dockerfile`: its folder as the context and a tag from the names
    /// (`Dockerfile` in `~/src/web` → `web:latest`, `Dockerfile.dev` → `web:dev`,
    /// `api.dockerfile` → `api:latest`).
    init(dockerfile: URL) {
        let folder = dockerfile.deletingLastPathComponent()
        contextPath = Self.displayPath(folder)
        dockerfilePath = dockerfile.lastPathComponent
        tag = Self.suggestedTag(dockerfileName: dockerfile.lastPathComponent, folderName: folder.lastPathComponent)
    }

    /// A path as the sheet shows it: the home folder as `~`.
    static func displayPath(_ url: URL) -> String {
        (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }

    /// How the Dockerfile field shows `dockerfile`: relative to `contextPath` when it's
    /// inside it, else in full.
    func dockerfileFieldText(for dockerfile: URL) -> String {
        let file = dockerfile.standardizedFileURL.path(percentEncoded: false)
        if let context = contextURL()?.standardizedFileURL.path(percentEncoded: false) {
            let prefix = context.hasSuffix("/") ? context : context + "/"
            if file.hasPrefix(prefix) { return String(file.dropFirst(prefix.count)) }
        }
        return Self.displayPath(dockerfile)
    }

    /// `web:latest` from a folder named "Web App" holding `Dockerfile`, and so on (see
    /// `init(dockerfile:)`).
    static func suggestedTag(dockerfileName: String, folderName: String) -> String {
        let lowered = dockerfileName.lowercased()
        var name = folderName
        var tag = "latest"
        for base in ["dockerfile", "containerfile"] {
            if lowered.hasPrefix(base + "."), lowered.count > base.count + 1 {
                tag = String(dockerfileName.dropFirst(base.count + 1))
            } else if lowered.hasSuffix("." + base), lowered.count > base.count + 1 {
                name = String(dockerfileName.dropLast(base.count + 1))
            }
        }
        let repository = sanitized(name, allowed: "._-", maxLength: 128)
        let cleanTag = sanitized(tag, allowed: "._-", maxLength: 128)
        return "\(repository.isEmpty ? "image" : repository):\(cleanTag.isEmpty ? "latest" : cleanTag)"
    }

    /// Lowercase letters, digits and `allowed`, with anything else as `-`, trimmed of
    /// separators at either end.
    private static func sanitized(_ text: String, allowed: String, maxLength: Int) -> String {
        let mapped = text.lowercased().map { character -> Character in
            if character.isASCII, character.isLetter || character.isNumber { return character }
            return allowed.contains(character) ? character : "-"
        }
        var result = String(mapped)
        while let first = result.first, !first.isLetter, !first.isNumber { result.removeFirst() }
        while let last = result.last, !last.isLetter, !last.isNumber { result.removeLast() }
        // Collapse runs of dashes a space-heavy name would leave.
        while result.contains("--") { result = result.replacingOccurrences(of: "--", with: "-") }
        return String(result.prefix(maxLength))
    }

    /// `KEY=value` for each row with a value, blank rows skipped. Nil when a row has a
    /// value but no key, or a key with spaces or `=`.
    static func buildArgPairs(_ entries: [KeyValueEntry]) -> [String]? {
        var result: [String] = []
        for entry in entries where !entry.isBlank {
            let key = entry.key.trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else { return nil }
            // A blank value keeps the Dockerfile's default.
            guard !entry.value.isEmpty else { continue }
            result.append("\(key)=\(entry.value)")
        }
        return result
    }

    /// `key=value` for each label, an empty value kept. Nil when a row has no key.
    static func labelPairs(_ entries: [KeyValueEntry]) -> [String]? {
        var result: [String] = []
        for entry in entries where !entry.isBlank {
            let key = entry.key.trimmingCharacters(in: .whitespaces)
            guard isValidKey(key) else { return nil }
            result.append("\(key)=\(entry.value)")
        }
        return result
    }

    private static func isValidKey(_ key: String) -> Bool {
        !key.isEmpty && !key.contains(where: \.isWhitespace) && !key.contains("=")
    }

    /// The build folder as typed, `~` expanded; nil when empty.
    func contextURL() -> URL? {
        let context = contextPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !context.isEmpty else { return nil }
        return URL(filePath: (context as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }

    /// The Dockerfile these fields name: the typed path (relative to the build folder
    /// unless absolute), or else the folder's own Dockerfile. Doesn't check it exists.
    func dockerfileURL() -> URL? {
        guard let contextURL = contextURL() else { return nil }
        let text = dockerfilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return DockerfileName.defaultFile(in: contextURL) }
        let expanded = (text as NSString).expandingTildeInPath
        return expanded.hasPrefix("/")
            ? URL(filePath: expanded, directoryHint: .notDirectory)
            : contextURL.appending(path: expanded, directoryHint: .notDirectory)
    }

    /// The request these fields make, or why they don't make one yet. Reads the disk.
    func request(environment: [String: String] = ProcessInfo.processInfo.environment)
        -> Result<ImageBuildRequest, ImageBuildDraftError>
    {
        guard let contextURL = contextURL() else { return .failure(.missingContext) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: contextURL.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return .failure(.contextNotFound) }

        guard let dockerfileURL = dockerfileURL() else { return .failure(.noDefaultDockerfile) }
        guard FileManager.default.isReadableFile(atPath: dockerfileURL.path(percentEncoded: false)) else {
            return .failure(.dockerfileNotFound)
        }

        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidTag(trimmedTag) else { return .failure(.invalidTag) }
        var additionalTags: [String] = []
        for entry in otherTags {
            let name = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            guard Self.isValidTag(name) else { return .failure(.invalidOtherTag(name)) }
            if name != trimmedTag, !additionalTags.contains(name) { additionalTags.append(name) }
        }

        var platforms: [String] = []
        if buildForARM64 { platforms.append(Self.arm64) }
        if buildForAMD64 { platforms.append(Self.amd64) }
        guard !platforms.isEmpty else { return .failure(.noPlatform) }

        guard let args = Self.buildArgPairs(buildArgs) else { return .failure(.invalidBuildArgs) }
        guard let labelPairs = Self.labelPairs(labels) else { return .failure(.invalidLabels) }

        var secretFiles: [String: URL] = [:]
        for entry in secrets where !entry.isBlank {
            let id = entry.key.trimmingCharacters(in: .whitespaces)
            guard Self.isValidKey(id), secretFiles[id] == nil else { return .failure(.invalidSecretID) }
            let path = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let expanded = (path as NSString).expandingTildeInPath
            let file = expanded.hasPrefix("/")
                ? URL(filePath: expanded, directoryHint: .notDirectory)
                : contextURL.appending(path: expanded, directoryHint: .notDirectory)
            guard !path.isEmpty, FileManager.default.isReadableFile(atPath: file.path(percentEncoded: false)) else {
                return .failure(.secretFileNotFound(id))
            }
            secretFiles[id] = file
        }

        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.contains(where: \.isWhitespace) else { return .failure(.invalidTarget) }
        if forwardSSHAgent, environment["SSH_AUTH_SOCK"]?.isEmpty ?? true {
            return .failure(.noSSHAgent)
        }

        return .success(ImageBuildRequest(
            contextDirectory: contextURL,
            dockerfile: dockerfileURL,
            tag: trimmedTag,
            additionalTags: additionalTags,
            platforms: platforms,
            buildArgs: args,
            labels: labelPairs,
            secrets: secretFiles,
            target: trimmedTarget,
            noCache: noCache,
            pull: pull,
            forwardSSHAgent: forwardSSHAgent
        ))
    }

    private static func isValidTag(_ tag: String) -> Bool {
        ImageReferenceInput.isPlausible(tag) && !tag.contains("@")
    }
}

/// Why the Build Image sheet can't build yet; `message` is shown under the fields.
enum ImageBuildDraftError: Error, Equatable, Sendable {
    case missingContext, contextNotFound, noDefaultDockerfile, dockerfileNotFound
    case invalidTag, invalidOtherTag(String), noPlatform
    case invalidBuildArgs, invalidLabels, invalidSecretID, secretFileNotFound(String)
    case invalidTarget, noSSHAgent

    var message: String {
        switch self {
        case .missingContext: "Choose the build folder."
        case .contextNotFound: "The build folder doesn't exist."
        case .noDefaultDockerfile: "The build folder has no Dockerfile or Containerfile. Choose one."
        case .dockerfileNotFound: "The Dockerfile doesn't exist or can't be read."
        case .invalidTag: "Name the image, e.g. myapp:latest (no spaces or digest)."
        case .invalidOtherTag(let name): "“\(name)” isn't a valid image name."
        case .noPlatform: "Choose at least one platform."
        case .invalidBuildArgs: "Each build argument needs a name without spaces or “=”."
        case .invalidLabels: "Each label needs a key without spaces or “=”."
        case .invalidSecretID: "Each secret needs its own id, without spaces or “=”."
        case .secretFileNotFound(let id): "The file for secret “\(id)” doesn't exist or can't be read."
        case .invalidTarget: "A target stage name has no spaces."
        case .noSSHAgent: "No SSH agent is running for Container (SSH_AUTH_SOCK isn't set)."
        }
    }
}

// MARK: - Running build

/// The build running now, or the last one until it's dismissed, with its output.
struct ImageBuild: Identifiable, Sendable {
    enum Status: Sendable, Equatable {
        case running
        case succeeded(reference: String)
        case failed(message: String)
        case cancelled
    }

    let id: UUID
    let request: ImageBuildRequest
    /// The app-side step ("Starting builder", "Building", "Unpacking built image").
    var step = "Starting builder"
    var status: Status = .running
    var output = BuildOutputScreen()

    var isRunning: Bool { status == .running }
}

// MARK: - Output

/// Turns BuildKit's terminal progress output into plain lines.
///
/// The builder only writes its progress for a terminal: it redraws a block of lines in
/// place with cursor-up (`ESC[nA`), column (`ESC[nG`) and erase (`ESC[K`, `ESC[J`)
/// sequences, coloured with SGR codes. This keeps a screen of lines and a cursor,
/// applies those sequences and drops colours, so the result reads like the terminal
/// would show it once the build ends.
struct BuildOutputScreen: Sendable, Hashable {
    /// The most lines kept; older ones are dropped from the top.
    static let maxLines = 5_000

    private(set) var lines: [String] = [""]
    private var row = 0
    private var column = 0
    /// An escape sequence (or UTF-8 character) cut off at the end of the last chunk.
    private var pending: [UInt8] = []

    /// All lines, empty ones at either end dropped.
    var text: String {
        var shown = lines[...]
        while let last = shown.last, last.isEmpty { shown.removeLast() }
        while let first = shown.first, first.isEmpty { shown.removeFirst() }
        return shown.joined(separator: "\n")
    }

    mutating func feed(_ data: Data) {
        var bytes = pending
        bytes.append(contentsOf: data)
        pending = []
        var index = 0
        var text: [UInt8] = []

        func flushText() {
            guard !text.isEmpty else { return }
            write(String(decoding: text, as: UTF8.self))
            text.removeAll(keepingCapacity: true)
        }

        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case 0x1B:  // ESC
                flushText()
                guard index + 1 < bytes.count else { pending = Array(bytes[index...]); return }
                if bytes[index + 1] == UInt8(ascii: "[") {
                    // CSI: parameters, then a final byte in 0x40...0x7E.
                    var end = index + 2
                    while end < bytes.count, !(0x40...0x7E).contains(bytes[end]) { end += 1 }
                    guard end < bytes.count else { pending = Array(bytes[index...]); return }
                    let parameters = String(decoding: bytes[(index + 2)..<end], as: UTF8.self)
                    applyCSI(parameters: parameters, final: bytes[end])
                    index = end + 1
                } else {
                    // A two-byte escape (e.g. `ESC 7`); nothing to show.
                    index += 2
                }
            case 0x0A:  // LF
                flushText()
                newLine()
                index += 1
            case 0x0D:  // CR
                flushText()
                column = 0
                index += 1
            case 0x08:  // BS
                flushText()
                column = max(0, column - 1)
                index += 1
            case 0x09:  // TAB
                text.append(contentsOf: Array("    ".utf8))
                index += 1
            case 0x00...0x1F, 0x7F:
                index += 1  // other control characters
            default:
                // Keep a UTF-8 sequence cut off at the end for the next chunk.
                if byte >= 0xC0 {
                    let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : 2
                    if index + length > bytes.count {
                        flushText()
                        pending = Array(bytes[index...])
                        return
                    }
                    text.append(contentsOf: bytes[index..<(index + length)])
                    index += length
                } else {
                    text.append(byte)
                    index += 1
                }
            }
        }
        flushText()
    }

    private mutating func newLine() {
        row += 1
        column = 0
        if row >= lines.count { lines.append("") }
        trim()
    }

    private mutating func trim() {
        let excess = lines.count - Self.maxLines
        guard excess > 0 else { return }
        lines.removeFirst(excess)
        row = max(0, row - excess)
    }

    /// Writes printable text at the cursor, overwriting what's there.
    private mutating func write(_ string: String) {
        var line = Array(lines[row])
        if line.count < column { line.append(contentsOf: repeatElement(" ", count: column - line.count)) }
        for character in string {
            if column < line.count {
                line[column] = character
            } else {
                line.append(character)
            }
            column += 1
        }
        lines[row] = String(line)
    }

    private mutating func applyCSI(parameters: String, final: UInt8) {
        // Private modes (`?25l` hides the cursor) don't change the text.
        guard !parameters.hasPrefix("?") else { return }
        let numbers = parameters.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) }
        let first = numbers.first.flatMap { $0 }
        switch final {
        case UInt8(ascii: "A"):  // cursor up
            row = max(0, row - max(1, first ?? 1))
        case UInt8(ascii: "B"):  // cursor down
            row += max(1, first ?? 1)
            while row >= lines.count { lines.append("") }
            trim()
        case UInt8(ascii: "G"):  // column, 1-based
            column = max(0, (first ?? 1) - 1)
        case UInt8(ascii: "C"):
            column += max(1, first ?? 1)
        case UInt8(ascii: "D"):
            column = max(0, column - max(1, first ?? 1))
        case UInt8(ascii: "K"):  // erase in line
            var line = Array(lines[row])
            switch first ?? 0 {
            case 0: if column < line.count { line.removeSubrange(column...) }
            case 1: for index in 0..<min(column + 1, line.count) { line[index] = " " }
            default: line = []
            }
            lines[row] = String(line)
        case UInt8(ascii: "J"):  // erase in display
            switch first ?? 0 {
            case 0:
                var line = Array(lines[row])
                if column < line.count { line.removeSubrange(column...) }
                lines[row] = String(line)
                lines.removeSubrange((row + 1)...)
            case 2, 3:
                lines = Array(repeating: "", count: row + 1)
            default:
                break
            }
        default:
            break  // colours (`m`) and anything else
        }
    }
}
