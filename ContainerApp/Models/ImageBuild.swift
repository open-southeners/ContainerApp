import Foundation

// MARK: - Request

/// One image build, as `container build` takes it: what the Build Image sheet sends to
/// `ContainerRuntime.buildImage(_:output:)`.
struct ImageBuildRequest: Sendable, Hashable {
    /// The build context: the folder whose files `COPY` and `ADD` can reach.
    var contextDirectory: URL
    /// The Dockerfile (or Containerfile) to build; may live outside the context.
    var dockerfile: URL
    /// The name the image gets, e.g. `myapp:latest`.
    var tag: String
    /// e.g. `["linux/arm64"]`; empty builds for the default platform.
    var platforms: [String] = []
    /// `KEY=value` pairs for `ARG`s, as `--build-arg` takes them.
    var buildArgs: [String] = []
    /// The stage to stop at (`--target`); empty builds the last one.
    var target: String = ""
    /// Ignores cached layers (`--no-cache`).
    var noCache = false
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

// MARK: - Form

/// The Build Image sheet's fields, as typed. `request()` checks them and turns them into
/// an `ImageBuildRequest`.
struct ImageBuildDraft: Sendable, Hashable {
    /// The platforms the sheet offers.
    enum Platform: String, CaseIterable, Sendable, Hashable, Identifiable {
        case arm64 = "linux/arm64"
        case amd64 = "linux/amd64"
        case both = "linux/arm64,linux/amd64"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .arm64: "linux/arm64 (this Mac)"
            case .amd64: "linux/amd64 (Intel)"
            case .both: "Both"
            }
        }

        var platforms: [String] { rawValue.split(separator: ",").map(String.init) }
    }

    var contextPath = ""
    var dockerfilePath = ""
    var tag = ""
    var platform: Platform = .arm64
    /// One `KEY=value` per line.
    var buildArgs = ""
    var target = ""
    var noCache = false

    init() {}

    /// Filled in for `dockerfile`: its folder as the context and a tag from the names
    /// (`Dockerfile` in `~/src/web` → `web:latest`, `Dockerfile.dev` → `web:dev`,
    /// `api.dockerfile` → `api:latest`).
    init(dockerfile: URL) {
        let folder = dockerfile.deletingLastPathComponent()
        contextPath = folder.path(percentEncoded: false)
        dockerfilePath = dockerfile.path(percentEncoded: false)
        tag = Self.suggestedTag(dockerfileName: dockerfile.lastPathComponent, folderName: folder.lastPathComponent)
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

    /// The `KEY=value` lines of `buildArgs`, blank lines skipped. Nil when a line has no
    /// key (`=value`, or no `=` at all is fine: it passes the host's value, like the CLI).
    static func parseBuildArgs(_ text: String) -> [String]? {
        var result: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[0]
            guard !key.isEmpty, !key.contains(where: \.isWhitespace) else { return nil }
            result.append(trimmed)
        }
        return result
    }

    /// The request these fields make, or why they don't make one yet. Reads the disk.
    func request() -> Result<ImageBuildRequest, ImageBuildDraftError> {
        let context = contextPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !context.isEmpty else { return .failure(.missingContext) }
        let contextURL = URL(filePath: (context as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: contextURL.path(percentEncoded: false), isDirectory: &isDirectory),
              isDirectory.boolValue
        else { return .failure(.contextNotFound) }

        let dockerfileText = dockerfilePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let dockerfileURL: URL
        if dockerfileText.isEmpty {
            guard let found = DockerfileName.defaultFile(in: contextURL) else {
                return .failure(.noDefaultDockerfile)
            }
            dockerfileURL = found
        } else {
            let expanded = (dockerfileText as NSString).expandingTildeInPath
            dockerfileURL = expanded.hasPrefix("/")
                ? URL(filePath: expanded, directoryHint: .notDirectory)
                : contextURL.appending(path: expanded, directoryHint: .notDirectory)
            guard FileManager.default.isReadableFile(atPath: dockerfileURL.path(percentEncoded: false)) else {
                return .failure(.dockerfileNotFound)
            }
        }

        let trimmedTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ImageReferenceInput.isPlausible(trimmedTag), !trimmedTag.contains("@") else {
            return .failure(.invalidTag)
        }
        guard let args = Self.parseBuildArgs(buildArgs) else { return .failure(.invalidBuildArgs) }
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.contains(where: \.isWhitespace) else { return .failure(.invalidTarget) }

        return .success(ImageBuildRequest(
            contextDirectory: contextURL,
            dockerfile: dockerfileURL,
            tag: trimmedTag,
            platforms: platform.platforms,
            buildArgs: args,
            target: trimmedTarget,
            noCache: noCache
        ))
    }
}

/// Why the Build Image sheet can't build yet; `message` is shown under the fields.
enum ImageBuildDraftError: Error, Equatable, Sendable {
    case missingContext, contextNotFound, noDefaultDockerfile, dockerfileNotFound
    case invalidTag, invalidBuildArgs, invalidTarget

    var message: String {
        switch self {
        case .missingContext: "Choose the build folder."
        case .contextNotFound: "The build folder doesn't exist."
        case .noDefaultDockerfile: "The build folder has no Dockerfile or Containerfile. Choose one."
        case .dockerfileNotFound: "The Dockerfile doesn't exist or can't be read."
        case .invalidTag: "Name the image, e.g. myapp:latest (no spaces or digest)."
        case .invalidBuildArgs: "Write build arguments as KEY=value, one per line."
        case .invalidTarget: "A target stage name has no spaces."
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
