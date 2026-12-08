import AppIntents
import UniformTypeIdentifiers

/// Shortcuts action that builds an image from a Dockerfile, or a folder holding one,
/// with the Dockerfile's folder as the build context. Container shows the Build Image
/// sheet with the output while it runs. Made into a Quick Action, it builds from
/// Finder's right-click menu.
struct BuildImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Build Image"
    static let description = IntentDescription(
        """
        Builds a container image from a Dockerfile, or the folder that holds one, using \
        the Dockerfile's folder as the build context. Returns the image's name.
        """,
        categoryName: "Images"
    )

    @Parameter(
        title: "Dockerfile",
        description: "A Dockerfile or Containerfile, or a folder that holds one.",
        supportedContentTypes: [.data, .folder]
    )
    var dockerfile: IntentFile

    @Parameter(
        title: "Name",
        description: "The image's name and tag, e.g. myapp:latest. Leave empty to name it after the folder."
    )
    var tag: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Build \(\.$dockerfile) as \(\.$tag)")
    }

    @Dependency private var model: ContainersViewModel

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let url = dockerfile.fileURL else {
            throw ContainerIntentError("Pick a Dockerfile saved on this Mac.")
        }
        FileReceiver.showDashboard()
        let reference = try await Self.build(url, tag: tag, in: model)
        let short = ContainersViewModel.shortReference(reference)
        return .result(value: short, dialog: "Built \(short).")
    }

    /// Fills the Build Image sheet for `url` (with `tag` when given), builds, and returns
    /// the image's full reference. Throws with the reason when it can't build or the
    /// build fails. Kept apart from `perform()` for tests.
    @MainActor
    static func build(_ url: URL, tag: String?, in model: ContainersViewModel) async throws -> String {
        guard model.imageBuild?.isRunning != true else {
            throw ContainerIntentError("Container is already building an image. Try again once it ends.")
        }
        let outcome = await Task.detached { FileDropResolver.resolve([url], kinds: .dockerfiles) }.value
        guard let dockerfile = outcome.dockerfiles.first else {
            throw ContainerIntentError(FileDropResolver.message(for: outcome) ?? "That isn't a Dockerfile.")
        }
        model.openBuildSheet(dockerfile: dockerfile)
        if let tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            model.buildDraft.tag = tag
        }
        let request: ImageBuildRequest
        switch model.buildDraft.request() {
        case .success(let built): request = built
        case .failure(let error): throw ContainerIntentError(error.message)
        }
        if let reference = await model.buildImage(request) {
            return reference
        }
        switch model.imageBuild?.status {
        case .failed(let message): throw ContainerIntentError("The build failed: \(message)")
        case .cancelled: throw ContainerIntentError("The build was stopped.")
        default: throw ContainerIntentError("The build didn't start.")
        }
    }
}
