import AppIntents
import CoreSpotlight

/// A container as Shortcuts and Spotlight see it: its name (which is its id) and image.
struct ContainerEntity: AppEntity, IndexedEntity, Hashable, Sendable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Container"
    static let defaultQuery = ContainerEntityQuery()

    let id: String
    var image: String

    init(id: String, image: String) {
        self.id = id
        self.image = image
    }

    init(_ container: ContainerSummary) {
        self.init(id: container.id, image: container.image)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(id)",
            subtitle: "\(image)",
            image: .init(systemName: "shippingbox")
        )
    }
}

/// Finds containers by name for Shortcuts' pickers and Spotlight.
struct ContainerEntityQuery: EntityStringQuery {
    @Dependency private var model: ContainersViewModel

    @MainActor
    func entities(for identifiers: [String]) async throws -> [ContainerEntity] {
        await containers().filter { identifiers.contains($0.id) }.map(ContainerEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [ContainerEntity] {
        await containers()
            .filter { $0.id.localizedCaseInsensitiveContains(string) || $0.image.localizedCaseInsensitiveContains(string) }
            .map(ContainerEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [ContainerEntity] {
        await containers().map(ContainerEntity.init)
    }

    /// The list, read now when the app has only just launched for the action.
    @MainActor
    private func containers() async -> [ContainerSummary] {
        if model.containers.isEmpty { await model.refresh(quiet: true) }
        return model.containers.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}

/// Shortcuts action that starts a stopped container.
struct StartContainerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Container"
    static let description = IntentDescription("Starts a stopped container.", categoryName: "Containers")

    @Parameter(title: "Container")
    var container: ContainerEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$container)")
    }

    @Dependency private var model: ContainersViewModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await Self.run(on: container.id, in: model) { model, summary in
            guard summary.state != .running else { return "\(summary.id) is already running." }
            await model.start(summary)
            return "Started \(summary.id)."
        }
    }

    /// Runs `action` on the container `id` and turns an error the app shows into one
    /// the action shows. Kept apart from `perform()` for tests.
    @MainActor
    static func run(
        on id: String, in model: ContainersViewModel,
        _ action: (ContainersViewModel, ContainerSummary) async -> String
    ) async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(try await outcome(on: id, in: model, action))")
    }

    @MainActor
    static func outcome(
        on id: String, in model: ContainersViewModel,
        _ action: (ContainersViewModel, ContainerSummary) async -> String
    ) async throws -> String {
        if model.containers.isEmpty { await model.refresh(quiet: true) }
        guard model.systemStatus == .running else {
            throw ContainerIntentError("The container system isn't running. Start it in Container first.")
        }
        guard let summary = model.containers.first(where: { $0.id == id }) else {
            throw ContainerIntentError("There's no container named \(id).")
        }
        model.errorMessage = nil
        let report = await action(model, summary)
        if let error = model.errorMessage {
            throw ContainerIntentError(error)
        }
        return report
    }
}

/// Shortcuts action that stops a running container.
struct StopContainerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Container"
    static let description = IntentDescription(
        "Stops a running container: its process gets the stop signal, then is killed after 5 seconds.",
        categoryName: "Containers"
    )

    @Parameter(title: "Container")
    var container: ContainerEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Stop \(\.$container)")
    }

    @Dependency private var model: ContainersViewModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await StartContainerIntent.run(on: container.id, in: model) { model, summary in
            guard summary.state == .running else { return "\(summary.id) isn't running." }
            await model.stop(summary)
            return "Stopped \(summary.id)."
        }
    }
}

/// Shortcuts action, and Spotlight's action for a container, that shows it in the
/// dashboard.
struct OpenContainerIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Container"
    static let description = IntentDescription(
        "Shows a container in Container's dashboard.", categoryName: "Containers"
    )

    @Parameter(title: "Container")
    var target: ContainerEntity

    @Dependency private var model: ContainersViewModel

    @MainActor
    func perform() async throws -> some IntentResult {
        FileReceiver.showDashboard()
        model.showContainer(id: target.id)
        return .result()
    }
}

extension ContainersViewModel {
    /// Gives Spotlight the containers when the list changed (names and images only, so
    /// starting and stopping doesn't index again). Does nothing until turned on at launch.
    func updateSpotlightIndex() {
        guard indexesContainersInSpotlight else { return }
        let entities = containers.map(ContainerEntity.init).sorted { $0.id < $1.id }
        guard entities != spotlightIndexed else { return }
        let previous = spotlightIndexed
        spotlightIndexed = entities
        Task.detached {
            let index = CSSearchableIndex.default()
            if let previous {
                let gone = Set(previous.map(\.id)).subtracting(entities.map(\.id))
                if !gone.isEmpty {
                    try? await index.deleteAppEntities(identifiedBy: Array(gone), ofType: ContainerEntity.self)
                }
            } else {
                // Containers deleted while the app wasn't running.
                try? await index.deleteAppEntities(ofType: ContainerEntity.self)
            }
            try? await index.indexAppEntities(entities)
        }
    }
}
