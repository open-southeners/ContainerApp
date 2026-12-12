import Foundation
import Testing
@testable import ContainerApp

@Suite("Command palette")
@MainActor
struct CommandPaletteTests {

    private func makeModel() -> ContainersViewModel {
        let runtime = MockContainerRuntime()
        return ContainersViewModel(
            runtime: runtime,
            composeRuntime: MockComposeRuntime(containerRuntime: runtime),
            composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "PaletteTests-\(UUID())")!)
        )
    }

    private let sample = [
        PaletteCommand("Go to Images", systemImage: "x", action: .show(.images)),
        PaletteCommand("Pull Image…", systemImage: "x", keywords: ["download"], action: .pullImage),
        PaletteCommand("Stop web", systemImage: "x", keywords: ["nginx:latest"], action: .stop(containerID: "web")),
        PaletteCommand("Start db", systemImage: "x", keywords: ["postgres:17"], action: .start(containerID: "db")),
    ]

    @Test("An empty query keeps the list in order")
    func emptyQuery() {
        #expect(CommandPalette.filter(sample, query: "  ") == sample)
    }

    @Test("Title starts rank above word starts, then matches inside words and keywords")
    func ranking() {
        #expect(CommandPalette.filter(sample, query: "im").map(\.title) == ["Go to Images", "Pull Image…"])
        #expect(CommandPalette.filter(sample, query: "pull").first?.title == "Pull Image…")
        #expect(CommandPalette.filter(sample, query: "download").map(\.title) == ["Pull Image…"])
        #expect(CommandPalette.filter(sample, query: "nginx").map(\.title) == ["Stop web"])
    }

    @Test("Every word has to match")
    func allWords() {
        #expect(CommandPalette.filter(sample, query: "stop web").map(\.title) == ["Stop web"])
        #expect(CommandPalette.filter(sample, query: "stop db").isEmpty)
    }

    @Test("Pages get ⌘1 onwards, System included")
    func shortcuts() {
        #expect(CommandPalette.shortcut(for: .all) == "⌘1")
        #expect(CommandPalette.sections.last == .system)
        #expect(CommandPalette.shortcut(for: .system) == "⌘\(CommandPalette.sections.count)")
    }

    @Test("A running system lists each container's actions; a stopped one offers to start it")
    func commandsFollowState() async throws {
        let model = makeModel()
        await model.refresh()
        let commands = CommandPalette.commands(for: model)
        let running = try #require(model.runningContainers.first)
        #expect(commands.contains { $0.action == .stop(containerID: running.id) })
        #expect(commands.contains { $0.action == .showContainer(id: running.id, tab: .logs) })
        #expect(commands.contains { $0.action == .runImage(reference: model.images[0].reference) })
        #expect(!commands.contains { $0.action == .startSystem })
        #expect(Set(commands.map(\.id)).count == commands.count)

        model.systemStatus = .stopped
        let stopped = CommandPalette.commands(for: model)
        #expect(stopped.contains { $0.action == .startSystem })
        #expect(!stopped.contains { $0.action == .stop(containerID: running.id) })
    }

    @Test("Performing commands moves around the dashboard and acts")
    func perform() async throws {
        let model = makeModel()
        await model.refresh()
        await model.perform(.show(.networks))
        #expect(model.sidebarSelection == .networks)

        let running = try #require(model.runningContainers.first)
        await model.perform(.showContainer(id: running.id, tab: .logs))
        #expect(model.sidebarSelection == .all)
        #expect(model.selectedContainerID == running.id)
        #expect(model.detailTab == .logs)

        await model.perform(.stop(containerID: running.id))
        #expect(model.containers.first { $0.id == running.id }?.state != .running)

        await model.perform(.togglePin(containerID: running.id))
        #expect(model.pinnedContainerIDs == [running.id])

        await model.perform(.runImage(reference: model.images[0].reference))
        #expect(model.isRunSheetPresented)
    }
}
