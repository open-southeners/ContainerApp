import AppIntents
import WidgetKit

// MARK: - Choosing a container

/// A container a widget can show, from the app's last snapshot.
struct ContainerEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Container"
    static let defaultQuery = ContainerQuery()

    var id: String
    var name: String
    var image: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(image)")
    }

    init(_ container: WidgetSnapshot.Container) {
        id = container.id
        name = container.name
        image = container.image
    }
}

struct ContainerQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ContainerEntity] {
        let containers = WidgetShared.readSnapshot()?.containers ?? []
        return identifiers.compactMap { id in containers.first { $0.id == id }.map(ContainerEntity.init) }
    }

    func suggestedEntities() async throws -> [ContainerEntity] {
        (WidgetShared.readSnapshot()?.containers ?? []).map(ContainerEntity.init)
    }

    /// The first running container, so a new widget shows something.
    func defaultResult() async -> ContainerEntity? {
        WidgetShared.readSnapshot()?.containers.first.map(ContainerEntity.init)
    }
}

/// The one-container widget's setting.
struct SelectContainerIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Container"
    static let description = IntentDescription("Pick the container this widget shows.")

    @Parameter(title: "Container")
    var container: ContainerEntity?

    init() {}

    init(container: ContainerEntity?) {
        self.container = container
    }
}

// MARK: - Buttons

/// Asks the app to start a container. The widget shows it as starting at once; the
/// app's next snapshot says how it went.
struct StartContainerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Container"
    static let isDiscoverable = false

    @Parameter(title: "Container ID")
    var containerID: String

    init() {}

    init(containerID: String) {
        self.containerID = containerID
    }

    func perform() async throws -> some IntentResult {
        try WidgetShared.send(WidgetRequest(kind: .start, containerID: containerID, date: Date()))
        WidgetIntentSupport.markPending(containerID, as: .running)
        return .result()
    }
}

/// Asks the app to stop a container.
struct StopContainerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Container"
    static let isDiscoverable = false

    @Parameter(title: "Container ID")
    var containerID: String

    init() {}

    init(containerID: String) {
        self.containerID = containerID
    }

    func perform() async throws -> some IntentResult {
        try WidgetShared.send(WidgetRequest(kind: .stop, containerID: containerID, date: Date()))
        WidgetIntentSupport.markPending(containerID, as: .stopped)
        return .result()
    }
}

/// Asks the app for a fresh snapshot.
struct RefreshWidgetsIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Containers"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        try WidgetShared.send(WidgetRequest(kind: .refresh, containerID: nil, date: Date()))
        return .result()
    }
}

enum WidgetIntentSupport {
    /// Shows a tapped container in its new state straight away, rather than waiting
    /// for the app's snapshot. The app overwrites it with the real state once done.
    static func markPending(_ id: String, as state: ContainerState) {
        guard var snapshot = WidgetShared.readSnapshot(),
              let index = snapshot.containers.firstIndex(where: { $0.id == id }) else { return }
        snapshot.containers[index].state = state
        if state != .running {
            snapshot.containers[index].cpuPercent = nil
            snapshot.containers[index].memoryBytes = nil
        }
        snapshot.containers = WidgetSnapshot.sorted(snapshot.containers)
        try? WidgetShared.writeSnapshot(snapshot)
    }
}
