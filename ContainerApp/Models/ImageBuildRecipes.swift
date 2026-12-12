import Foundation

/// How each image built in the app was built, so Rebuild can run the same build again
/// without the form. Keyed by the image's full reference (each of its tags), kept as
/// JSON in UserDefaults.
enum ImageBuildRecipes {
    static let key = "imageBuildRecipes"

    static func load(from defaults: UserDefaults) -> [String: ImageBuildRequest] {
        guard let data = defaults.data(forKey: key),
              let recipes = try? JSONDecoder().decode([String: ImageBuildRequest].self, from: data)
        else { return [:] }
        return recipes
    }

    static func save(_ recipes: [String: ImageBuildRequest], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(recipes) else { return }
        defaults.set(data, forKey: key)
    }

    /// Why `request` can't run again as it is, e.g. its Dockerfile was moved; nil when
    /// its folder and files are still there.
    static func problem(with request: ImageBuildRequest, fileManager: FileManager = .default) -> String? {
        var isDirectory: ObjCBool = false
        let context = request.contextDirectory.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: context, isDirectory: &isDirectory), isDirectory.boolValue else {
            return "The build folder \(ImageBuildDraft.displayPath(request.contextDirectory)) is gone."
        }
        guard fileManager.fileExists(atPath: request.dockerfile.path(percentEncoded: false)) else {
            return "The Dockerfile \(ImageBuildDraft.displayPath(request.dockerfile)) is gone."
        }
        for (id, file) in request.secrets.sorted(by: { $0.key < $1.key })
        where !fileManager.fileExists(atPath: file.path(percentEncoded: false)) {
            return "The file for secret \(id) is gone."
        }
        return nil
    }
}

extension ImageBuildDraft {
    /// The form filled in from an earlier build, to change it before building again.
    init(request: ImageBuildRequest) {
        self.init()
        contextPath = Self.displayPath(request.contextDirectory)
        tag = ContainersViewModel.shortReference(request.tag)
        otherTags = request.additionalTags.map { KeyValueEntry(key: ContainersViewModel.shortReference($0)) }
        if !request.platforms.isEmpty {
            buildForARM64 = request.platforms.contains(Self.arm64)
            buildForAMD64 = request.platforms.contains(Self.amd64)
        }
        buildArgs = request.buildArgs.map(Self.entry)
        labels = request.labels.map(Self.entry)
        secrets = request.secrets.sorted { $0.key < $1.key }
            .map { KeyValueEntry(key: $0.key, value: Self.displayPath($0.value)) }
        target = request.target
        noCache = request.noCache
        pull = request.pull
        forwardSSHAgent = request.forwardSSHAgent
        dockerfilePath = dockerfileFieldText(for: request.dockerfile)
    }

    private static func entry(_ pair: String) -> KeyValueEntry {
        let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        return KeyValueEntry(key: String(parts[0]), value: parts.count > 1 ? String(parts[1]) : "")
    }
}
