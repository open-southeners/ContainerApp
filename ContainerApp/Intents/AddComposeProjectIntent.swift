import AppIntents
import UniformTypeIdentifiers

/// Shortcuts action that adds compose files, or the folders that hold them, as Compose
/// projects, and can start their services. Made into a Quick Action, it adds a project
/// from Finder's right-click menu.
struct AddComposeProjectIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Compose Project"
    static let description = IntentDescription(
        """
        Adds compose files, or the folders that hold them, to Container's Compose projects, \
        and can start their services. Use it in a Quick Action to add a project from \
        Finder's right-click menu.
        """,
        categoryName: "Compose"
    )

    @Parameter(
        title: "Compose Files",
        description: "Compose files, or folders that hold a compose.yaml or docker-compose.yml.",
        supportedContentTypes: [.yaml, .folder]
    )
    var files: [IntentFile]

    @Parameter(
        title: "Start Services",
        description: "Run the projects' services (compose up) once they're added.",
        default: false
    )
    var startServices: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$files) to Container") {
            \.$startServices
        }
    }

    @Dependency private var model: ContainersViewModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let report = try await Self.add(
            files.compactMap(\.fileURL), startingServices: startServices, in: model
        )
        ComposeFileReceiver.showDashboard()
        return .result(dialog: "\(report)")
    }

    /// Adds `urls`, starts the new projects' services when asked, and says what happened.
    /// Throws when nothing could be added. Kept apart from `perform()` for tests.
    @MainActor
    static func add(
        _ urls: [URL], startingServices: Bool, in model: ContainersViewModel
    ) async throws -> String {
        guard let outcome = await model.openComposeFiles(urls)?.value else {
            throw ComposeIntentError("Pick compose files or folders saved on this Mac.")
        }
        guard !outcome.accepted.isEmpty else {
            throw ComposeIntentError(
                ComposeDropResolver.message(for: outcome) ?? "Nothing could be added.")
        }
        let projects = outcome.accepted.compactMap { url in
            model.composeProjects.first { $0.id == url.standardizedFileURL.path }
        }
        let names = ListFormatter.localizedString(byJoining: projects.map(\.displayName))

        var report: String
        if startingServices {
            var failed: [String] = []
            for project in projects {
                model.errorMessage = nil
                await model.upProject(project).value
                if model.errorMessage != nil { failed.append(project.displayName) }
            }
            report = failed.isEmpty
                ? "Added and started \(names)."
                : "Added \(names), but \(ListFormatter.localizedString(byJoining: failed)) didn't start. "
                    + "Container shows why."
        } else {
            report = "Added \(names)."
        }
        if let skipped = ComposeDropResolver.message(for: outcome) {
            report += " " + skipped.replacingOccurrences(of: " The others were added.", with: "")
        }
        return report
    }
}

/// An error a Shortcuts action shows as is.
struct ComposeIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// Puts the action in Spotlight and the Shortcuts app without making a shortcut first.
struct ContainerAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddComposeProjectIntent(),
            phrases: ["Add a Compose project to \(.applicationName)"],
            shortTitle: "Add Compose Project",
            systemImageName: "square.stack.3d.up"
        )
    }
}
