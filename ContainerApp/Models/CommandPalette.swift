import Foundation

/// One thing the ⌘K command palette can do.
struct PaletteCommand: Identifiable, Hashable, Sendable {
    enum Action: Hashable, Sendable {
        case show(SidebarSection)
        case showContainer(id: String, tab: ContainerDetailTab)
        case start(containerID: String)
        case stop(containerID: String)
        case openShell(containerID: String)
        case togglePin(containerID: String)
        case recreate(containerID: String)
        case runContainer
        case runImage(reference: String)
        case showImage(id: String)
        case rebuild(imageID: String)
        case buildImage
        case pullImage
        case checkImageUpdates
        case addComposeProject
        case upProject(id: String)
        case stopProject(id: String)
        case startSystem
        case stopSystem
        case refresh
        case openSettings
    }

    var id: String
    var title: String
    var subtitle: String?
    var systemImage: String
    /// More words the search matches, e.g. the image of a container.
    var keywords: [String] = []
    /// The keyboard shortcut shown beside it, e.g. `⌘1`.
    var shortcut: String?
    var action: Action

    init(
        _ title: String, subtitle: String? = nil, systemImage: String,
        keywords: [String] = [], shortcut: String? = nil, action: Action
    ) {
        self.id = "\(action)"
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.keywords = keywords
        self.shortcut = shortcut
        self.action = action
    }
}

/// Builds and searches the command palette's list.
enum CommandPalette {
    /// The pages, in the order of their ⌘1… shortcuts.
    static let sections: [SidebarSection] = SidebarGroup.allCases.flatMap(\.sections)

    /// `⌘1` for the first page, and so on up to `⌘9`.
    static func shortcut(for section: SidebarSection) -> String? {
        guard let index = sections.firstIndex(of: section), index < 9 else { return nil }
        return "⌘\(index + 1)"
    }

    /// Everything the palette offers in the app's current state: pages, app-wide
    /// actions, then each container, image and Compose project.
    @MainActor
    static func commands(for model: ContainersViewModel) -> [PaletteCommand] {
        let running = model.systemStatus == .running
        var commands: [PaletteCommand] = sections.map { section in
            PaletteCommand(
                "Go to \(section.displayName)", systemImage: section.systemImage,
                keywords: ["page", "section"], shortcut: shortcut(for: section), action: .show(section)
            )
        }
        if running {
            commands += [
                PaletteCommand("Run Container…", systemImage: "play.circle", keywords: ["new", "create"],
                               shortcut: "⇧⌘N", action: .runContainer),
                PaletteCommand("Pull Image…", systemImage: "arrow.down.circle", keywords: ["download"],
                               shortcut: "⇧⌘P", action: .pullImage),
                PaletteCommand("Build Image…", systemImage: "hammer", keywords: ["dockerfile"],
                               shortcut: "⇧⌘B", action: .buildImage),
                PaletteCommand("Check Images for Updates", systemImage: "arrow.triangle.2.circlepath",
                               keywords: ["registry", "newer"], action: .checkImageUpdates),
                PaletteCommand("Stop Container System", systemImage: "stop.fill", action: .stopSystem),
            ]
        } else if model.systemStatus == .stopped {
            commands.append(PaletteCommand("Start Container System", systemImage: "play.fill", action: .startSystem))
        }
        commands += [
            PaletteCommand("Add Compose Project…", systemImage: "plus", keywords: ["compose", "yaml"],
                           shortcut: "⌘O", action: .addComposeProject),
            PaletteCommand("Refresh", systemImage: "arrow.clockwise", keywords: ["reload"], shortcut: "⌘R",
                           action: .refresh),
            PaletteCommand("Settings…", systemImage: "gearshape", keywords: ["preferences"], shortcut: "⌘,",
                           action: .openSettings),
        ]
        guard running else { return commands }

        for container in model.containers.sorted(by: { $0.id < $1.id }) {
            let id = container.id
            let words = [container.image]
            let isRunning = container.state == .running
            commands.append(PaletteCommand(
                id, subtitle: "\(container.state.displayName) · \(container.image)",
                systemImage: "shippingbox", keywords: words + ["container"],
                action: .showContainer(id: id, tab: .overview)
            ))
            if isRunning {
                commands += [
                    PaletteCommand("Stop \(id)", systemImage: "stop.circle", keywords: words, action: .stop(containerID: id)),
                    PaletteCommand("Open Shell in \(id)", systemImage: "terminal", keywords: words + ["exec", "terminal"],
                                   action: .openShell(containerID: id)),
                    PaletteCommand("Show Stats of \(id)", systemImage: "chart.xyaxis.line", keywords: words + ["cpu", "memory"],
                                   action: .showContainer(id: id, tab: .stats)),
                ]
            } else {
                commands.append(PaletteCommand("Start \(id)", systemImage: "play.circle", keywords: words,
                                               action: .start(containerID: id)))
            }
            commands.append(PaletteCommand("Show Logs of \(id)", systemImage: "doc.text", keywords: words,
                                           action: .showContainer(id: id, tab: .logs)))
            commands.append(PaletteCommand(
                model.isPinned(container) ? "Unpin \(id)" : "Pin \(id) to the Menu Bar",
                systemImage: model.isPinned(container) ? "pin.slash" : "pin", keywords: words + ["favourite", "favorite"],
                action: .togglePin(containerID: id)
            ))
            if container.imageReference != nil {
                commands.append(PaletteCommand("Recreate \(id) with Latest Image…", systemImage: "arrow.triangle.2.circlepath",
                                               keywords: words + ["update"], action: .recreate(containerID: id)))
            }
        }

        for image in model.sortedImages {
            let name = ContainersViewModel.shortReference(image.reference)
            commands.append(PaletteCommand(name, subtitle: "Image", systemImage: "square.3.layers.3d",
                                           keywords: ["image"], action: .showImage(id: image.id)))
            commands.append(PaletteCommand("Run \(name)…", systemImage: "play.circle", keywords: ["image", "container"],
                                           action: .runImage(reference: image.reference)))
            if model.buildRecipe(for: image) != nil {
                commands.append(PaletteCommand("Rebuild \(name)", systemImage: "hammer", keywords: ["build", "image"],
                                               action: .rebuild(imageID: image.id)))
            }
        }

        for project in model.composeProjects {
            commands += [
                PaletteCommand("Up \(project.displayName)", subtitle: "Compose project", systemImage: "play.fill",
                               keywords: ["compose", "start"], action: .upProject(id: project.id)),
                PaletteCommand("Stop \(project.displayName)", subtitle: "Compose project", systemImage: "stop.fill",
                               keywords: ["compose", "down"], action: .stopProject(id: project.id)),
            ]
        }
        return commands
    }

    /// The commands matching `query`, best first: every word of the query has to be
    /// found in the title or keywords; a match at the start of the title, then of a
    /// word, ranks above one inside a word. An empty query keeps the list as it is.
    static func filter(_ commands: [PaletteCommand], query: String) -> [PaletteCommand] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return commands }
        let scored = commands.enumerated().compactMap { index, command -> (Int, Int, PaletteCommand)? in
            guard let score = score(command, words: words) else { return nil }
            return (score, index, command)
        }
        return scored.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    /// Lower is better; nil when a word isn't found.
    private static func score(_ command: PaletteCommand, words: [String]) -> Int? {
        let title = command.title.lowercased()
        let haystack = ([title, command.subtitle?.lowercased() ?? ""] + command.keywords.map { $0.lowercased() })
            .joined(separator: " ")
        var total = 0
        for word in words {
            if title.hasPrefix(word) {
                total += 0
            } else if title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(word) }) {
                total += 1
            } else if title.contains(word) {
                total += 2
            } else if haystack.contains(word) {
                total += 3
            } else {
                return nil
            }
        }
        return total
    }
}

extension ContainersViewModel {
    /// Does what a palette command (or its keyboard shortcut) asks. Commands that need
    /// a window's own state (Settings, the Pull Image sheet, the Compose open panel)
    /// are handled by the palette's view instead.
    func perform(_ action: PaletteCommand.Action) async {
        switch action {
        case .show(let section):
            sidebarSelection = section
        case .showContainer(let id, let tab):
            showContainer(id: id)
            detailTab = tab
        case .start(let id):
            if let container = containers.first(where: { $0.id == id }) { await start(container) }
        case .stop(let id):
            if let container = containers.first(where: { $0.id == id }) { await stop(container) }
        case .openShell(let id):
            if let container = containers.first(where: { $0.id == id }) { openShell(container) }
        case .togglePin(let id):
            if let container = containers.first(where: { $0.id == id }) { togglePin(container) }
        case .recreate(let id):
            if let container = containers.first(where: { $0.id == id }) {
                showContainer(id: id)
                containerToRecreate = container
            }
        case .runContainer:
            openRunSheet()
        case .runImage(let reference):
            openRunSheet(image: reference)
        case .showImage(let id):
            if let image = images.first(where: { $0.id == id }) { showImage(image) }
        case .rebuild(let id):
            if let image = images.first(where: { $0.id == id }) { await rebuild(image) }
        case .buildImage:
            openBuildSheet()
        case .checkImageUpdates:
            sidebarSelection = .images
            await checkImageUpdates()
        case .upProject(let id):
            if let project = composeProjects.first(where: { $0.id == id }) {
                sidebarSelection = .compose
                selectedComposeProjectID = id
                await upProject(project).value
            }
        case .stopProject(let id):
            if let project = composeProjects.first(where: { $0.id == id }) {
                sidebarSelection = .compose
                selectedComposeProjectID = id
                await downProject(project).value
            }
        case .startSystem:
            await startSystem()
        case .stopSystem:
            await stopSystem()
        case .refresh:
            await refresh()
        case .pullImage, .addComposeProject, .openSettings:
            break
        }
    }
}
