import Foundation

// MARK: - Pinned containers

extension ContainersViewModel {
    func isPinned(_ container: ContainerSummary) -> Bool {
        pinnedContainerIDs.contains(container.id)
    }

    /// Pins `container` (first in the menu bar, notified when it starts or stops
    /// outside the app) or unpins it. Pins stay by name, so a container deleted and
    /// made again with the same name is still pinned.
    func togglePin(_ container: ContainerSummary) {
        if let index = pinnedContainerIDs.firstIndex(of: container.id) {
            pinnedContainerIDs.remove(at: index)
        } else {
            pinnedContainerIDs.append(container.id)
            // Asks for notifications the first time, as a finished task does.
            completionNotifier?.prepare()
        }
        PinnedContainers.save(pinnedContainerIDs, to: composeStore.defaults)
    }

    /// The pinned containers that exist, in the order they were pinned.
    var pinnedContainers: [ContainerSummary] {
        pinnedContainerIDs.compactMap { id in containers.first { $0.id == id } }
    }
}

// MARK: - Rebuild

extension ContainersViewModel {
    /// How `image` was built in the app, when it was.
    func buildRecipe(for image: ImageSummary) -> ImageBuildRequest? {
        if let recipe = buildRecipes[image.reference] { return recipe }
        let short = Self.shortReference(image.reference)
        return buildRecipes.first { Self.shortReference($0.key) == short }?.value
    }

    /// Remembers a successful build under each name it gave the image.
    func rememberBuild(_ request: ImageBuildRequest, as reference: String) {
        for name in [reference] + request.additionalTags {
            buildRecipes[name] = request
        }
        ImageBuildRecipes.save(buildRecipes, to: composeStore.defaults)
    }

    /// Runs `image`'s last build again with the same settings, showing its output in
    /// the Build Image sheet. Says why in the dashboard's banner when it can't.
    func rebuild(_ image: ImageSummary) async {
        guard let recipe = buildRecipe(for: image) else { return }
        guard imageBuild?.isRunning != true else {
            openBuildSheet()
            return
        }
        if let problem = ImageBuildRecipes.problem(with: recipe) {
            errorMessage = "\(Self.shortReference(image.reference)) can't be rebuilt: \(problem) Use Edit Build… to pick it again."
            return
        }
        openBuildSheet()
        buildDraft = ImageBuildDraft(request: recipe)
        await buildImage(recipe)
    }

    /// Opens the Build Image sheet filled in as `image` was last built, to change it first.
    func editBuild(of image: ImageSummary) {
        guard let recipe = buildRecipe(for: image), openBuildSheet() else { return }
        buildDraft = ImageBuildDraft(request: recipe)
    }
}

// MARK: - System page

extension ContainersViewModel {
    /// Rereads the running system's details; cleared while it isn't running.
    func loadSystemInfo() async {
        guard systemStatus == .running else {
            systemInfo = nil
            systemInfoError = nil
            return
        }
        do {
            systemInfo = try await runtime.systemInfo()
            systemInfoError = nil
        } catch {
            systemInfoError = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Rereads the container services' log for `systemLogWindow`.
    func loadSystemLogs() async {
        isLoadingSystemLogs = true
        defer { isLoadingSystemLogs = false }
        do {
            systemLogEntries = try await runtime.systemLogs(last: systemLogWindow)
            systemLogError = nil
        } catch {
            systemLogError = (error as? ContainerRuntimeError)?.errorDescription ?? error.localizedDescription
        }
    }
}
