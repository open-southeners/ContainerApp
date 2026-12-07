import AppKit
import Foundation
import Testing
@testable import ContainerApp

/// A scratch folder under the temporary directory, removed when the test ends.
private final class ScratchFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "ComposeDropResolverTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, _ text: String) throws -> URL {
        let file = url.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func folder(_ path: String) throws -> URL {
        let folder = url.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

private let composeYAML = """
services:
  web:
    image: nginx
"""

@Suite("Dropping compose files")
struct ComposeDropResolverTests {

    @Test("A compose file is accepted whatever its name")
    func acceptsComposeFile() throws {
        let scratch = try ScratchFolder()
        let file = try scratch.file("app/stack.dev.yml", composeYAML)
        let outcome = ComposeDropResolver.resolve([file])
        #expect(outcome.accepted == [file])
        #expect(outcome.rejected.isEmpty)
        #expect(ComposeDropResolver.message(for: outcome) == nil)
    }

    @Test("A folder resolves to its compose file, preferring compose.yaml")
    func folderPicksDefaultName() throws {
        let scratch = try ScratchFolder()
        try scratch.file("app/docker-compose.yml", composeYAML)
        let preferred = try scratch.file("app/compose.yaml", composeYAML)
        let outcome = ComposeDropResolver.resolve([scratch.url.appending(path: "app")])
        #expect(outcome.accepted.map(\.lastPathComponent) == [preferred.lastPathComponent])
    }

    @Test("A folder without a compose file is rejected")
    func folderWithoutComposeFile() throws {
        let scratch = try ScratchFolder()
        let folder = try scratch.folder("empty")
        let outcome = ComposeDropResolver.resolve([folder])
        #expect(outcome.accepted.isEmpty)
        #expect(outcome.rejected == [.noComposeFile("empty")])
    }

    @Test("Non-YAML files and YAML without services are rejected")
    func rejectsOtherFiles() throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("Dockerfile", "FROM alpine")
        let workflow = try scratch.file("ci.yml", "on: push\njobs: {}\n")
        let outcome = ComposeDropResolver.resolve([dockerfile, workflow])
        #expect(outcome.accepted.isEmpty)
        #expect(outcome.rejected == [.notYAML("Dockerfile"), .notCompose("ci.yml")])
        #expect(ComposeDropResolver.message(for: outcome) == "2 dropped items aren't compose files.")
    }

    @Test("A missing file is unreadable")
    func missingFile() throws {
        let scratch = try ScratchFolder()
        let missing = scratch.url.appending(path: "gone.yaml")
        #expect(ComposeDropResolver.resolve([missing]).rejected == [.unreadable("gone.yaml")])
    }

    @Test("Good items are kept next to bad ones, without duplicates")
    func mixedDrop() throws {
        let scratch = try ScratchFolder()
        let file = try scratch.file("app/compose.yaml", composeYAML)
        let readme = try scratch.file("README.md", "hi")
        let outcome = ComposeDropResolver.resolve([file, scratch.url.appending(path: "app"), readme])
        #expect(outcome.accepted.count == 1)
        #expect(outcome.rejected == [.notYAML("README.md")])
        #expect(ComposeDropResolver.message(for: outcome)?.hasSuffix("The others were added.") == true)
    }
}

@MainActor
@Suite("Dropped compose projects in the view model")
struct ComposeDropViewModelTests {

    private func makeModel() throws -> (ContainersViewModel, ComposeProjectStore) {
        let suiteName = "ComposeDropViewModelTests-\(UUID())"
        let store = ComposeProjectStore(defaults: try #require(UserDefaults(suiteName: suiteName)))
        let model = ContainersViewModel(
            runtime: MockContainerRuntime(),
            composeRuntime: MockComposeRuntime(),
            composeStore: store
        )
        return (model, store)
    }

    @Test("Dropped files are registered and the last one is shown")
    func registersAndSelects() async throws {
        let scratch = try ScratchFolder()
        let first = try scratch.file("one/compose.yaml", composeYAML)
        let second = try scratch.file("two/compose.yaml", composeYAML)
        let (model, store) = try makeModel()

        await model.openComposeFiles([first, scratch.url.appending(path: "two")])?.value
        #expect(store.paths() == [first.standardizedFileURL.path, second.standardizedFileURL.path])
        #expect(model.sidebarSelection == .compose)
        #expect(model.selectedComposeProjectID == second.standardizedFileURL.path)
        #expect(model.composeProjects.map(\.id).contains(second.standardizedFileURL.path))
        #expect(model.composeDropNotice == nil)

        // Dropping a registered file again only selects it.
        await model.openComposeFiles([first])?.value
        #expect(store.paths().count == 2)
        #expect(model.selectedComposeProjectID == first.standardizedFileURL.path)
    }

    @Test("A drop with nothing usable only leaves a notice")
    func rejectedDrop() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("Dockerfile", "FROM alpine")
        let (model, store) = try makeModel()

        await model.openComposeFiles([dockerfile])?.value
        #expect(store.paths().isEmpty)
        #expect(model.sidebarSelection != .compose)
        #expect(model.composeDropNotice?.contains("Dockerfile") == true)
    }

    @Test("Every file an open-documents event names is read")
    func openDocumentsEvent() throws {
        let urls = [URL(fileURLWithPath: "/tmp/a/compose.yaml"), URL(fileURLWithPath: "/tmp/b")]
        let list = NSAppleEventDescriptor.list()
        for (index, url) in urls.enumerated() {
            list.insert(NSAppleEventDescriptor(fileURL: url), at: index + 1)
        }
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(list, forKeyword: keyDirectObject)
        #expect(ComposeFileReceiver.fileURLs(in: event).map(\.path) == urls.map(\.path))
    }
}

@MainActor
@Suite("Add Compose Project Shortcuts action")
struct AddComposeProjectIntentTests {

    private func makeModel() throws -> (ContainersViewModel, ComposeProjectStore) {
        let store = ComposeProjectStore(
            defaults: try #require(UserDefaults(suiteName: "AddComposeProjectIntentTests-\(UUID())")))
        let mock = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: mock,
            composeRuntime: MockComposeRuntime(containerRuntime: mock),
            composeStore: store
        )
        return (model, store)
    }

    @Test("Adds the projects and names them")
    func addsProjects() async throws {
        let scratch = try ScratchFolder()
        let file = try scratch.file("shop/compose.yaml", composeYAML)
        let readme = try scratch.file("README.md", "hi")
        let (model, store) = try makeModel()

        let report = try await AddComposeProjectIntent.add(
            [scratch.url.appending(path: "shop"), readme], startingServices: false, in: model)
        #expect(store.paths() == [file.standardizedFileURL.path])
        #expect(report.hasPrefix("Added shop."))
        #expect(report.contains("README.md"))
        #expect(!report.contains("The others were added"))
    }

    @Test("Starts the services when asked")
    func startsServices() async throws {
        let scratch = try ScratchFolder()
        try scratch.file("shop/compose.yaml", composeYAML)
        let (model, _) = try makeModel()

        let report = try await AddComposeProjectIntent.add(
            [scratch.url.appending(path: "shop")], startingServices: true, in: model)
        #expect(report == "Added and started shop.")
    }

    @Test("Fails when nothing can be added")
    func nothingToAdd() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("Dockerfile", "FROM alpine")
        let (model, store) = try makeModel()

        await #expect(throws: ComposeIntentError.self) {
            try await AddComposeProjectIntent.add([dockerfile], startingServices: false, in: model)
        }
        #expect(store.paths().isEmpty)
    }
}
