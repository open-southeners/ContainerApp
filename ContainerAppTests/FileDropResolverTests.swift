import AppKit
import Foundation
import Testing
@testable import ContainerApp

/// A scratch folder under the temporary directory, removed when the test ends.
private final class ScratchFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "FileDropResolverTests-\(UUID().uuidString)", directoryHint: .isDirectory)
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

@Suite("Dropping compose files and Dockerfiles")
struct FileDropResolverTests {

    @Test("A compose file is accepted whatever its name")
    func acceptsComposeFile() throws {
        let scratch = try ScratchFolder()
        let file = try scratch.file("app/stack.dev.yml", composeYAML)
        let outcome = FileDropResolver.resolve([file])
        #expect(outcome.accepted == [file])
        #expect(outcome.rejected.isEmpty)
        #expect(FileDropResolver.message(for: outcome) == nil)
    }

    @Test("A folder resolves to its compose file, preferring compose.yaml")
    func folderPicksDefaultName() throws {
        let scratch = try ScratchFolder()
        try scratch.file("app/docker-compose.yml", composeYAML)
        let preferred = try scratch.file("app/compose.yaml", composeYAML)
        let outcome = FileDropResolver.resolve([scratch.url.appending(path: "app")])
        #expect(outcome.accepted.map(\.lastPathComponent) == [preferred.lastPathComponent])
    }

    @Test("A folder without a compose file is rejected")
    func folderWithoutComposeFile() throws {
        let scratch = try ScratchFolder()
        let folder = try scratch.folder("empty")
        let outcome = FileDropResolver.resolve([folder])
        #expect(outcome.accepted.isEmpty)
        #expect(outcome.rejected == [.emptyFolder("empty")])
        #expect(FileDropResolver.message(for: outcome) == "“empty” has no compose file, Dockerfile or Containerfile.")
    }

    @Test("Other files and YAML without services are rejected")
    func rejectsOtherFiles() throws {
        let scratch = try ScratchFolder()
        let readme = try scratch.file("README.md", "hi")
        let workflow = try scratch.file("ci.yml", "on: push\njobs: {}\n")
        let outcome = FileDropResolver.resolve([readme, workflow])
        #expect(outcome.accepted.isEmpty)
        #expect(outcome.rejected == [.unsupported("README.md"), .notCompose("ci.yml")])
        #expect(FileDropResolver.message(for: outcome) == "2 dropped items aren't compose files or Dockerfiles.")
    }

    @Test("Dockerfiles go to the build list, compose files to projects")
    func routesDockerfiles() throws {
        let scratch = try ScratchFolder()
        let compose = try scratch.file("shop/compose.yaml", composeYAML)
        let dockerfile = try scratch.file("api/Dockerfile", "FROM alpine")
        let named = try scratch.file("web/web.dockerfile", "FROM alpine")
        let outcome = FileDropResolver.resolve([compose, dockerfile, named])
        #expect(outcome.accepted == [compose])
        #expect(outcome.dockerfiles == [dockerfile, named])
        #expect(outcome.rejected.isEmpty)
        #expect(FileDropResolver.message(for: outcome) == "Only “Dockerfile” opens: build one Dockerfile at a time.")
    }

    @Test("A folder builds from its Dockerfile unless it holds a compose file")
    func folderWithDockerfile() throws {
        let scratch = try ScratchFolder()
        try scratch.file("api/Containerfile", "FROM alpine")
        try scratch.file("shop/Dockerfile", "FROM alpine")
        try scratch.file("shop/compose.yaml", composeYAML)
        let outcome = FileDropResolver.resolve([scratch.url.appending(path: "api"), scratch.url.appending(path: "shop")])
        #expect(outcome.dockerfiles.map(\.lastPathComponent) == ["Containerfile"])
        #expect(outcome.accepted.map(\.lastPathComponent) == ["compose.yaml"])
    }

    @Test("Each service takes only its own kind")
    func kinds() throws {
        let scratch = try ScratchFolder()
        let compose = try scratch.file("shop/compose.yaml", composeYAML)
        let dockerfile = try scratch.file("shop/Dockerfile", "FROM alpine")
        let folder = scratch.url.appending(path: "shop")

        let composeOnly = FileDropResolver.resolve([dockerfile, folder], kinds: .compose)
        #expect(composeOnly.accepted.map(\.lastPathComponent) == [compose.lastPathComponent])
        #expect(composeOnly.dockerfiles.isEmpty)
        #expect(composeOnly.rejected == [.unsupported("Dockerfile")])
        #expect(FileDropResolver.message(for: composeOnly)?.hasPrefix("“Dockerfile” isn't a compose file.") == true)

        let buildOnly = FileDropResolver.resolve([compose, folder], kinds: .dockerfiles)
        #expect(buildOnly.accepted.isEmpty)
        #expect(buildOnly.dockerfiles.map(\.lastPathComponent) == ["Dockerfile"])
        #expect(buildOnly.rejected == [.unsupported("compose.yaml")])
        #expect(FileDropResolver.message(for: buildOnly) == "“compose.yaml” isn't a Dockerfile or Containerfile. The others were used.")
    }

    @Test("A missing file is unreadable")
    func missingFile() throws {
        let scratch = try ScratchFolder()
        let missing = scratch.url.appending(path: "gone.yaml")
        #expect(FileDropResolver.resolve([missing]).rejected == [.unreadable("gone.yaml")])
    }

    @Test("Good items are kept next to bad ones, without duplicates")
    func mixedDrop() throws {
        let scratch = try ScratchFolder()
        let file = try scratch.file("app/compose.yaml", composeYAML)
        let readme = try scratch.file("README.md", "hi")
        let outcome = FileDropResolver.resolve([file, scratch.url.appending(path: "app"), readme])
        #expect(outcome.accepted.count == 1)
        #expect(outcome.rejected == [.unsupported("README.md")])
        #expect(FileDropResolver.message(for: outcome)?.hasSuffix("The others were used.") == true)
    }
}

@MainActor
@Suite("Dropped files in the view model")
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

        await model.openFiles([first, scratch.url.appending(path: "two")])?.value
        #expect(store.paths() == [first.standardizedFileURL.path, second.standardizedFileURL.path])
        #expect(model.sidebarSelection == .compose)
        #expect(model.selectedComposeProjectID == second.standardizedFileURL.path)
        #expect(model.composeProjects.map(\.id).contains(second.standardizedFileURL.path))
        #expect(model.fileDropNotice == nil)

        // Dropping a registered file again only selects it.
        await model.openFiles([first])?.value
        #expect(store.paths().count == 2)
        #expect(model.selectedComposeProjectID == first.standardizedFileURL.path)
    }

    @Test("A drop with nothing usable only leaves a notice")
    func rejectedDrop() async throws {
        let scratch = try ScratchFolder()
        let readme = try scratch.file("README.md", "hi")
        let (model, store) = try makeModel()

        await model.openFiles([readme])?.value
        #expect(store.paths().isEmpty)
        #expect(model.sidebarSelection != .compose)
        #expect(!model.isBuildSheetPresented)
        #expect(model.fileDropNotice?.contains("README.md") == true)
    }

    @Test("A dropped Dockerfile opens the Build Image sheet filled in")
    func dockerfileOpensBuildSheet() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("Web App/Dockerfile.dev", "FROM alpine")
        let (model, store) = try makeModel()

        await model.openFiles([dockerfile])?.value
        #expect(store.paths().isEmpty)
        #expect(model.isBuildSheetPresented)
        #expect(model.sidebarSelection == .images)
        #expect(model.buildDraft.dockerfilePath == dockerfile.path(percentEncoded: false))
        #expect(model.buildDraft.contextPath == dockerfile.deletingLastPathComponent().path(percentEncoded: false))
        #expect(model.buildDraft.tag == "web-app:dev")
        #expect(model.fileDropNotice == nil)
    }

    @Test("Building from the sheet adds and selects the image")
    func buildsImage() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("api/Dockerfile", "FROM alpine")
        let (model, _) = try makeModel()
        model.openBuildSheet(dockerfile: dockerfile)

        let request = try model.buildDraft.request().get()
        let reference = await model.buildImage(request)
        #expect(reference == "docker.io/library/api:latest")
        #expect(model.imageBuild?.status == .succeeded(reference: "docker.io/library/api:latest"))
        #expect(model.imageBuild?.output.text.contains("RUN apk add") == true)
        #expect(model.imageActionResult == "Built api:latest")
        #expect(model.images.contains { $0.reference == reference })
        #expect(model.selectedImageID == model.images.first { $0.reference == reference }?.id)

        // Going back to the form keeps the fields.
        model.dismissFinishedBuild()
        #expect(model.imageBuild == nil)
        #expect(model.buildDraft.tag == "api:latest")
    }

    @Test("A failed build keeps its output and says why")
    func failedBuild() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("api/Dockerfile", "FROM alpine")
        let (model, _) = try makeModel()
        model.openBuildSheet(dockerfile: dockerfile)
        model.buildDraft.target = "fail"

        let reference = await model.buildImage(try model.buildDraft.request().get())
        #expect(reference == nil)
        guard case .failed(let message) = model.imageBuild?.status else {
            Issue.record("Expected a failed build, got \(String(describing: model.imageBuild?.status))")
            return
        }
        #expect(message.contains("exit code: 1"))
        #expect(model.imageBuild?.output.text.contains("ERROR: process") == true)
        #expect(model.imageActionResult == nil)
    }

    @Test("A Dockerfile dropped during a build doesn't replace it")
    func dropDuringBuild() async throws {
        let scratch = try ScratchFolder()
        let first = try scratch.file("one/Dockerfile", "FROM alpine")
        let second = try scratch.file("two/Dockerfile", "FROM alpine")
        let (model, _) = try makeModel()
        model.openBuildSheet(dockerfile: first)
        let request = try model.buildDraft.request().get()
        let build = Task { await model.buildImage(request) }
        while model.imageBuild == nil { await Task.yield() }

        await model.openFiles([second])?.value
        #expect(model.buildDraft.tag == "one:latest")
        #expect(model.fileDropNotice?.hasPrefix("A build is running.") == true)
        _ = await build.value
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
        #expect(FileReceiver.fileURLs(in: event).map(\.path) == urls.map(\.path))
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

        await #expect(throws: ContainerIntentError.self) {
            try await AddComposeProjectIntent.add([dockerfile], startingServices: false, in: model)
        }
        #expect(store.paths().isEmpty)
    }
}

@MainActor
@Suite("Build Image Shortcuts action")
struct BuildImageIntentTests {

    private func makeModel() throws -> ContainersViewModel {
        let store = ComposeProjectStore(
            defaults: try #require(UserDefaults(suiteName: "BuildImageIntentTests-\(UUID())")))
        return ContainersViewModel(
            runtime: MockContainerRuntime(), composeRuntime: MockComposeRuntime(), composeStore: store)
    }

    @Test("Builds a folder's Dockerfile under the given name")
    func buildsWithTag() async throws {
        let scratch = try ScratchFolder()
        try scratch.file("api/Dockerfile", "FROM alpine")
        let model = try makeModel()

        let reference = try await BuildImageIntent.build(
            scratch.url.appending(path: "api"), tag: "registry.local/api:2", in: model)
        #expect(reference == "registry.local/api:2")
        #expect(model.isBuildSheetPresented)
        #expect(model.images.contains { $0.reference == reference })
    }

    @Test("Names the image after the folder when no name is given")
    func defaultTag() async throws {
        let scratch = try ScratchFolder()
        let dockerfile = try scratch.file("api/Dockerfile", "FROM alpine")
        let model = try makeModel()

        let reference = try await BuildImageIntent.build(dockerfile, tag: nil, in: model)
        #expect(reference == "docker.io/library/api:latest")
    }

    @Test("Fails with the reason for something that isn't a Dockerfile")
    func notADockerfile() async throws {
        let scratch = try ScratchFolder()
        let readme = try scratch.file("README.md", "hi")
        let model = try makeModel()

        await #expect(throws: ContainerIntentError.self) {
            try await BuildImageIntent.build(readme, tag: nil, in: model)
        }
        #expect(model.imageBuild == nil)
    }
}
