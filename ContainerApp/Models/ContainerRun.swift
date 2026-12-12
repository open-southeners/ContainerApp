import Foundation

// MARK: - Request

/// One container to create and start, as `container run -d` takes it: what the Run
/// Container sheet sends to `ContainerRuntime.runContainer(_:progress:)`. Each field
/// holds its flag's values in the CLI's own text form, so the runtime hands them to the
/// same parser the CLI uses.
struct ContainerRunRequest: Sendable, Hashable {
    /// The image to run, e.g. `nginx:latest`; pulled first when it isn't on this Mac.
    var image: String
    /// The container's name (`--name`), which is also its id; nil lets the system pick one.
    var name: String?
    /// Arguments after the image: the command, or arguments for the entrypoint.
    var arguments: [String] = []
    /// Replaces the image's entrypoint (`--entrypoint`).
    var entrypoint: String?
    /// The working directory inside the container (`-w`).
    var workingDirectory: String?
    /// `name|uid[:gid]` to run as (`-u`).
    var user: String?
    /// `KEY=value` pairs (`-e`).
    var environment: [String] = []
    /// `[host-ip:]host-port:container-port[/protocol]` (`-p`).
    var publishedPorts: [String] = []
    /// `source:target[:options]`, the source an absolute host path or a volume name (`-v`).
    var volumes: [String] = []
    /// `key=value` labels (`-l`).
    var labels: [String] = []
    /// Networks to attach to (`--network`); empty uses the default one.
    var networks: [String] = []
    /// CPUs (`-c`); nil uses the system default.
    var cpus: Int64?
    /// Memory as `--memory` takes it, e.g. `2048M`; nil uses the system default.
    var memory: String?
    /// e.g. `linux/amd64` (`--platform`); nil picks the image's, else this Mac's.
    var platform: String?
    /// Deletes the container once it stops (`--rm`).
    var removeWhenStopped = false
    /// Mounts the root filesystem read-only (`--read-only`).
    var readOnly = false
    /// Runs an init process that forwards signals and reaps zombies (`--init`).
    var useInit = false
    /// Runs amd64 binaries with Rosetta (`--rosetta`); amd64 images get it anyway.
    var rosetta = false
    /// Forwards this Mac's SSH agent into the container (`--ssh`).
    var forwardSSHAgent = false
    /// Exposes virtualization to the container (`--virtualization`).
    var virtualization = false
    /// Starts the container once it's made; false only creates it, like `container create`.
    var startAfterCreate = true
    /// Files of `KEY=value` lines (`--env-file`), absolute paths.
    var envFiles: [String] = []
    /// Other names the container answers to on its network (`--network <name>,alias=…`).
    var networkAliases: [String] = []
    /// `path[:options]` tmpfs mounts (`--tmpfs`).
    var tmpfs: [String] = []
    /// Size of `/dev/shm`, e.g. `64M` (`--shm-size`).
    var shmSize: String?
    /// Nameserver addresses (`--dns`).
    var dnsServers: [String] = []
    /// Search domains (`--dns-search`).
    var dnsSearchDomains: [String] = []
    /// resolv.conf options, e.g. `ndots:2` (`--dns-option`).
    var dnsOptions: [String] = []
    /// The default domain (`--dns-domain`).
    var dnsDomain: String?
    /// Leaves DNS unconfigured in the container (`--no-dns`).
    var noDNS = false
    /// Linux capabilities to add and drop, e.g. `CAP_NET_ADMIN` or `ALL` (`--cap-add`, `--cap-drop`).
    var capAdd: [String] = []
    var capDrop: [String] = []
    /// `type=soft[:hard]` resource limits, e.g. `nofile=1024:4096` (`--ulimit`).
    var ulimits: [String] = []
    /// Raw arguments added to the kernel's boot command line (`--kernel-arg`).
    var kernelArgs: [String] = []

    /// The `--network` values: each network, with the aliases on the first (the
    /// default network when none is chosen).
    var networkSpecs: [String] {
        guard !networkAliases.isEmpty else { return networks }
        var specs = networks.isEmpty ? ["default"] : networks
        specs[0] += networkAliases.map { ",alias=\($0)" }.joined()
        return specs
    }

    /// The same run as a `container` command line, for the sheet to show and copy.
    var commandLine: String {
        var words = startAfterCreate ? ["container", "run", "-d"] : ["container", "create"]
        if let name { words += ["--name", name] }
        if let platform { words += ["--platform", platform] }
        if let cpus { words += ["-c", String(cpus)] }
        if let memory { words += ["-m", memory] }
        for value in environment { words += ["-e", value] }
        for value in publishedPorts { words += ["-p", value] }
        for value in volumes { words += ["-v", value] }
        for value in labels { words += ["-l", value] }
        for value in networkSpecs { words += ["--network", value] }
        for value in envFiles { words += ["--env-file", value] }
        for value in tmpfs { words += ["--tmpfs", value] }
        if let shmSize { words += ["--shm-size", shmSize] }
        if noDNS { words.append("--no-dns") }
        for value in dnsServers { words += ["--dns", value] }
        for value in dnsSearchDomains { words += ["--dns-search", value] }
        for value in dnsOptions { words += ["--dns-option", value] }
        if let dnsDomain { words += ["--dns-domain", dnsDomain] }
        for value in capAdd { words += ["--cap-add", value] }
        for value in capDrop { words += ["--cap-drop", value] }
        for value in ulimits { words += ["--ulimit", value] }
        for value in kernelArgs { words += ["--kernel-arg", value] }
        if let workingDirectory { words += ["-w", workingDirectory] }
        if let user { words += ["-u", user] }
        if let entrypoint { words += ["--entrypoint", entrypoint] }
        if removeWhenStopped { words.append("--rm") }
        if readOnly { words.append("--read-only") }
        if useInit { words.append("--init") }
        if rosetta { words.append("--rosetta") }
        if forwardSSHAgent { words.append("--ssh") }
        if virtualization { words.append("--virtualization") }
        words.append(image)
        words += arguments
        return words.map(ShellWords.quoted).joined(separator: " ")
    }
}

/// A run in progress: what it runs and how far the image fetch has got.
struct ContainerLaunch: Identifiable, Sendable, Hashable {
    let id: UUID
    let request: ContainerRunRequest
    var progress = ImageTransferProgress()
}

// MARK: - Shell words

/// Splits a command typed into a text field into arguments the way a shell would, and
/// quotes them back for display. Handles single and double quotes and backslashes; no
/// variables, globs or other expansion.
enum ShellWords {
    /// The words in `text`, or nil when a quote is left open.
    static func split(_ text: String) -> [String]? {
        var words: [String] = []
        var word = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        for character in text {
            if escaped {
                word.append(character)
                escaped = false
                continue
            }
            switch quote {
            case "'":
                if character == "'" { quote = nil } else { word.append(character) }
            case "\"":
                if character == "\"" {
                    quote = nil
                } else if character == "\\" {
                    escaped = true
                } else {
                    word.append(character)
                }
            default:
                if character == "'" || character == "\"" {
                    quote = character
                    inWord = true
                } else if character == "\\" {
                    escaped = true
                    inWord = true
                } else if character.isWhitespace {
                    if inWord { words.append(word) }
                    word = ""
                    inWord = false
                } else {
                    word.append(character)
                    inWord = true
                }
            }
        }
        guard quote == nil, !escaped else { return nil }
        if inWord { words.append(word) }
        return words
    }

    /// `word` as a shell reads it back: unchanged when it's safe, else single-quoted.
    static func quoted(_ word: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=@%+,")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(safe.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}

// MARK: - Form

/// The Run Container sheet's fields, as typed. `request(existingNames:)` checks them
/// and turns them into a `ContainerRunRequest`.
struct ContainerRunDraft: Sendable, Hashable {
    static let arm64 = "linux/arm64"
    static let amd64 = "linux/amd64"

    var image = ""
    var name = ""
    /// The command, as a shell would split it; empty runs the image's own.
    var command = ""
    var entrypoint = ""
    var workingDirectory = ""
    var user = ""
    var environment: [KeyValueEntry] = []
    /// `key` is the host port (optionally `ip:port`), `value` the container's
    /// (optionally `/udp`).
    var ports: [KeyValueEntry] = []
    /// `key` is a host folder or volume name, `value` the path inside (optionally `:ro`).
    var mounts: [KeyValueEntry] = []
    var labels: [KeyValueEntry] = []
    /// A network's name; empty uses the default one.
    var network = ""
    /// Uses `cpus` and `memoryBytes` instead of the system's defaults.
    var customResources = false
    var cpus = 4
    var memoryBytes: UInt64 = 1 << 30
    /// "" picks the image's platform, else `arm64` or `amd64`.
    var platform = ""
    var removeWhenStopped = false
    var readOnly = false
    var useInit = false
    var rosetta = false
    var forwardSSHAgent = false
    var virtualization = false
    /// Advanced options, typed as the CLI takes them; lists split as a shell would
    /// (and at commas, for names and addresses).
    var startAfterCreate = true
    var envFiles = ""
    var networkAliases = ""
    var tmpfs = ""
    var shmSize = ""
    var noDNS = false
    var dnsServers = ""
    var dnsSearchDomains = ""
    var dnsOptions = ""
    var dnsDomain = ""
    var capAdd = ""
    var capDrop = ""
    var ulimits = ""
    var kernelArgs = ""

    /// Whether any advanced option differs from its default, to open that section.
    var hasAdvancedOptions: Bool {
        !startAfterCreate || noDNS
            || [envFiles, networkAliases, tmpfs, shmSize, dnsServers, dnsSearchDomains, dnsOptions,
                dnsDomain, capAdd, capDrop, ulimits, kernelArgs]
            .contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    init() {}

    /// Filled in for `image`, with a name made from it (`nginx:latest` → `nginx`) unless
    /// `existingNames` already has that name.
    init(image: String, existingNames: Set<String> = []) {
        self.image = image
        let suggested = Self.suggestedName(for: image)
        if !suggested.isEmpty, !existingNames.contains(suggested) { name = suggested }
    }

    /// `ghcr.io/owner/web-app:1.2` → `web-app`: the image's last path component without
    /// its tag or digest, cut to what a container name allows.
    static func suggestedName(for image: String) -> String {
        var last = image.split(separator: "/").last.map(String.init) ?? ""
        if let at = last.firstIndex(of: "@") { last = String(last[..<at]) }
        if let colon = last.firstIndex(of: ":") { last = String(last[..<colon]) }
        let mapped = String(last.map { $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) ? $0 : "-" })
        var result = mapped
        while let first = result.first, !first.isLetter, !first.isNumber { result.removeFirst() }
        result = String(result.prefix(63))
        return isValidName(result) ? result : ""
    }

    /// A container name `container` accepts: a letter or digit, then at least one more
    /// of letters, digits, `_`, `.` or `-`, at most 63 in all.
    static func isValidName(_ name: String) -> Bool {
        name.count <= 63 && name.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.-]+$"#, options: .regularExpression) != nil
    }

    /// `8080` or `127.0.0.1:8080`, and `80` or `53/udp`; ranges like `8000-8010` too.
    static func portSpec(host: String, container: String) -> String? {
        let host = host.trimmingCharacters(in: .whitespaces)
        let container = container.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !container.isEmpty else { return nil }
        let hostPort = host.split(separator: ":").last.map(String.init) ?? ""
        let pieces = container.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let containerPort = String(pieces[0])
        if pieces.count == 2, !["tcp", "udp"].contains(pieces[1].lowercased()) { return nil }
        guard isPortOrRange(hostPort), isPortOrRange(containerPort) else { return nil }
        return "\(host):\(container)"
    }

    private static func isPortOrRange(_ text: String) -> Bool {
        let bounds = text.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(bounds.count) else { return false }
        return bounds.allSatisfy { bound in
            guard let port = Int(bound) else { return false }
            return (1...65535).contains(port)
        }
    }

    /// `source:target[:options]` for a mount row: a host folder (`~` expanded, which
    /// must exist) or a volume name, then an absolute path inside the container.
    static func volumeSpec(source rawSource: String, target rawTarget: String) -> Result<String, ContainerRunDraftError> {
        let source = rawSource.trimmingCharacters(in: .whitespaces)
        let target = rawTarget.trimmingCharacters(in: .whitespaces)
        guard target.hasPrefix("/") else { return .failure(.invalidMount(source.isEmpty ? target : source)) }
        let targetPath = target.split(separator: ":", maxSplits: 1).first.map(String.init) ?? target
        if targetPath.contains(where: \.isWhitespace) { return .failure(.invalidMount(source)) }
        // A target alone makes an anonymous volume, as `-v /path` does.
        guard !source.isEmpty else { return .success(target) }
        if source.hasPrefix("/") || source.hasPrefix("~") {
            let path = (source as NSString).expandingTildeInPath
            guard !path.contains(":") else { return .failure(.invalidMount(source)) }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                return .failure(.mountSourceNotFound(source))
            }
            return .success("\(path):\(target)")
        }
        guard source.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else {
            return .failure(.invalidMount(source))
        }
        return .success("\(source):\(target)")
    }

    /// The request these fields make, or why they don't make one yet. Mount rows naming
    /// a folder read the disk.
    func request(
        existingNames: Set<String> = [],
        environment hostEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Result<ContainerRunRequest, ContainerRunDraftError> {
        let image = image.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !image.isEmpty else { return .failure(.missingImage) }
        guard ImageReferenceInput.isPlausible(image) else { return .failure(.invalidImage) }

        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            guard Self.isValidName(name) else { return .failure(.invalidName) }
            guard !existingNames.contains(name) else { return .failure(.nameInUse(name)) }
        }

        guard let arguments = ShellWords.split(command) else { return .failure(.unbalancedQuotes) }

        guard let environmentPairs = ImageBuildDraft.labelPairs(environment) else {
            return .failure(.invalidEnvironment)
        }
        guard let labelPairs = ImageBuildDraft.labelPairs(labels) else { return .failure(.invalidLabels) }

        var publishedPorts: [String] = []
        for entry in ports where !entry.isBlank {
            guard let spec = Self.portSpec(host: entry.key, container: entry.value) else {
                return .failure(.invalidPort(entry.key.isEmpty ? entry.value : entry.key))
            }
            publishedPorts.append(spec)
        }

        var volumes: [String] = []
        for entry in mounts where !entry.isBlank {
            switch Self.volumeSpec(source: entry.key, target: entry.value) {
            case .success(let spec): volumes.append(spec)
            case .failure(let error): return .failure(error)
            }
        }

        if forwardSSHAgent, hostEnvironment["SSH_AUTH_SOCK"]?.isEmpty ?? true {
            return .failure(.noSSHAgent)
        }

        func optional(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let networkName = network.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let envFileWords = ShellWords.split(envFiles),
              let tmpfsWords = ShellWords.split(tmpfs),
              let ulimitWords = ShellWords.split(ulimits),
              let kernelArgWords = ShellWords.split(kernelArgs)
        else { return .failure(.unbalancedQuotes) }

        var envFilePaths: [String] = []
        for word in envFileWords {
            let path = (word as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else {
                return .failure(.envFileNotFound(word))
            }
            envFilePaths.append(path)
        }
        if let bad = tmpfsWords.first(where: { !$0.hasPrefix("/") }) {
            return .failure(.invalidTmpfs(bad))
        }
        if let bad = ulimitWords.first(where: { !Self.isUlimit($0) }) {
            return .failure(.invalidUlimit(bad))
        }
        let shm = optional(shmSize)
        if let shm, !Self.isSize(shm) { return .failure(.invalidShmSize(shm)) }
        let aliases = Self.names(networkAliases)
        if let bad = aliases.first(where: { !Self.isHostName($0) }) {
            return .failure(.invalidAlias(bad))
        }

        return .success(ContainerRunRequest(
            image: image,
            name: name.isEmpty ? nil : name,
            arguments: arguments,
            entrypoint: optional(entrypoint),
            workingDirectory: optional(workingDirectory),
            user: optional(user),
            environment: environmentPairs,
            publishedPorts: publishedPorts,
            volumes: volumes,
            labels: labelPairs,
            networks: networkName.isEmpty ? [] : [networkName],
            cpus: customResources ? Int64(cpus) : nil,
            memory: customResources ? "\(memoryBytes >> 20)M" : nil,
            platform: platform.isEmpty ? nil : platform,
            removeWhenStopped: removeWhenStopped,
            readOnly: readOnly,
            useInit: useInit,
            rosetta: rosetta,
            forwardSSHAgent: forwardSSHAgent,
            virtualization: virtualization,
            startAfterCreate: startAfterCreate,
            envFiles: envFilePaths,
            networkAliases: aliases,
            tmpfs: tmpfsWords,
            shmSize: shm,
            dnsServers: noDNS ? [] : Self.names(dnsServers),
            dnsSearchDomains: noDNS ? [] : Self.names(dnsSearchDomains),
            dnsOptions: noDNS ? [] : Self.names(dnsOptions),
            dnsDomain: noDNS ? nil : optional(dnsDomain),
            noDNS: noDNS,
            capAdd: Self.names(capAdd).map { $0.uppercased() },
            capDrop: Self.names(capDrop).map { $0.uppercased() },
            ulimits: ulimitWords,
            kernelArgs: kernelArgWords
        ))
    }

    /// Words in `text` split at spaces and commas, for names and addresses.
    static func names(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
    }

    /// `nofile=1024` or `nofile=1024:4096`; the system checks the type's name.
    static func isUlimit(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z_]+=(-1|\d+|unlimited)(:(-1|\d+|unlimited))?$"#, options: .regularExpression) != nil
    }

    /// `64M`, `1G`, `512m`, `1.5GB` or a plain number of bytes.
    static func isSize(_ text: String) -> Bool {
        text.range(of: #"^\d+(\.\d+)?\s*([KMGTPkmgtp]i?[Bb]?)?$"#, options: .regularExpression) != nil
    }

    /// A DNS label or dotted name, as a network alias has to be.
    static func isHostName(_ text: String) -> Bool {
        text.count <= 253
            && text.range(of: #"^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$"#,
                          options: .regularExpression) != nil
    }
}

/// Why the Run Container sheet can't run yet; `message` is shown under the fields.
enum ContainerRunDraftError: Error, Equatable, Sendable {
    case missingImage, invalidImage, invalidName, nameInUse(String), unbalancedQuotes
    case invalidEnvironment, invalidLabels, invalidPort(String)
    case invalidMount(String), mountSourceNotFound(String), noSSHAgent
    case envFileNotFound(String), invalidTmpfs(String), invalidUlimit(String)
    case invalidShmSize(String), invalidAlias(String)

    var message: String {
        switch self {
        case .missingImage: "Choose an image to run."
        case .invalidImage: "That isn't an image reference, e.g. nginx:latest."
        case .invalidName: "A name starts with a letter or digit and has 2–63 letters, digits, _, . or -."
        case .nameInUse(let name): "A container named \(name) already exists."
        case .unbalancedQuotes: "The command has a quote that isn't closed."
        case .invalidEnvironment: "Each environment variable needs a name without spaces or =."
        case .invalidLabels: "Each label needs a key without spaces or =."
        case .invalidPort(let port): "“\(port)” isn't a port: give a host port and a container port, e.g. 8080 and 80."
        case .invalidMount(let mount): "“\(mount)” isn't a mount: give a folder or volume name, and an absolute path inside."
        case .mountSourceNotFound(let path): "\(path) doesn't exist."
        case .noSSHAgent: "No SSH agent is running for Container to forward."
        case .envFileNotFound(let path): "The environment file \(path) doesn't exist."
        case .invalidTmpfs(let mount): "“\(mount)” isn't a tmpfs mount: give an absolute path, optionally with :options."
        case .invalidUlimit(let limit): "“\(limit)” isn't a limit: use type=soft or type=soft:hard, e.g. nofile=1024:4096."
        case .invalidShmSize(let size): "“\(size)” isn't a size, e.g. 64M or 1G."
        case .invalidAlias(let alias): "“\(alias)” isn't a network alias: use letters, digits, - and dots."
        }
    }
}
