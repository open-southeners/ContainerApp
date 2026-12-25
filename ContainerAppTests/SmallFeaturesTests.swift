import Foundation
import Testing
@testable import ContainerApp

@MainActor
private func makeModel(defaults: UserDefaults? = nil) -> (ContainersViewModel, MockContainerRuntime) {
    let runtime = MockContainerRuntime()
    let model = ContainersViewModel(
        runtime: runtime,
        composeRuntime: MockComposeRuntime(containerRuntime: runtime),
        composeStore: ComposeProjectStore(defaults: defaults ?? UserDefaults(suiteName: "SmallFeatures-\(UUID())")!)
    )
    return (model, runtime)
}

/// A build folder holding a Dockerfile, deleted with the returned closure.
private func makeBuildFolder() throws -> (URL, () -> Void) {
    let folder = FileManager.default.temporaryDirectory.appending(path: "rebuild-\(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("FROM alpine\n".utf8).write(to: folder.appending(path: "Dockerfile"))
    return (folder, { try? FileManager.default.removeItem(at: folder) })
}

// MARK: - Rebuild

@Suite("Rebuild")
@MainActor
struct RebuildTests {

    @Test("A build is remembered under its names and survives a relaunch")
    func remembers() async throws {
        let (folder, cleanUp) = try makeBuildFolder()
        defer { cleanUp() }
        let defaults = UserDefaults(suiteName: "Rebuild-\(UUID())")!
        let (model, _) = makeModel(defaults: defaults)
        await model.refresh()
        let request = ImageBuildRequest(
            contextDirectory: folder, dockerfile: folder.appending(path: "Dockerfile"),
            tag: "web-app:dev", buildArgs: ["VERSION=2"], noCache: true
        )
        let reference = try #require(await model.buildImage(request))
        let image = try #require(model.images.first { $0.reference == reference })
        #expect(model.buildRecipe(for: image) == request)

        let (relaunched, _) = makeModel(defaults: defaults)
        #expect(relaunched.buildRecipes[reference] == request)
    }

    @Test("Rebuild runs the same build again")
    func rebuilds() async throws {
        let (folder, cleanUp) = try makeBuildFolder()
        defer { cleanUp() }
        let (model, _) = makeModel()
        await model.refresh()
        let request = ImageBuildRequest(
            contextDirectory: folder, dockerfile: folder.appending(path: "Dockerfile"), tag: "web-app:dev"
        )
        let reference = try #require(await model.buildImage(request))
        model.dismissFinishedBuild()
        let image = try #require(model.images.first { $0.reference == reference })

        await model.rebuild(image)
        #expect(model.imageBuild?.request == request)
        #expect(model.imageBuild?.status == .succeeded(reference: reference))
        #expect(model.isBuildSheetPresented)
    }

    @Test("A build whose folder is gone says so instead of building")
    func missingFolder() async throws {
        let (folder, cleanUp) = try makeBuildFolder()
        let (model, _) = makeModel()
        await model.refresh()
        let request = ImageBuildRequest(
            contextDirectory: folder, dockerfile: folder.appending(path: "Dockerfile"), tag: "web-app:dev"
        )
        let reference = try #require(await model.buildImage(request))
        model.dismissFinishedBuild()
        let image = try #require(model.images.first { $0.reference == reference })
        cleanUp()

        #expect(ImageBuildRecipes.problem(with: request) != nil)
        await model.rebuild(image)
        #expect(model.imageBuild == nil)
        #expect(model.errorMessage?.contains("can't be rebuilt") == true)
    }

    @Test("Edit Build fills the form back in to the same request")
    func draftRoundTrip() throws {
        let (folder, cleanUp) = try makeBuildFolder()
        defer { cleanUp() }
        let secret = folder.appending(path: "token.txt")
        try Data("x".utf8).write(to: secret)
        let request = ImageBuildRequest(
            contextDirectory: folder, dockerfile: folder.appending(path: "Dockerfile"),
            tag: "web-app:dev", additionalTags: ["web-app:latest"], platforms: [ImageBuildDraft.amd64],
            buildArgs: ["VERSION=2"], labels: ["team=web"], secrets: ["token": secret],
            target: "runtime", noCache: true, pull: true
        )
        let draft = ImageBuildDraft(request: request)
        #expect(draft.buildForAMD64 && !draft.buildForARM64)
        #expect(draft.dockerfilePath == "Dockerfile")
        let rebuilt = try draft.request().get()
        #expect(rebuilt.contextDirectory.standardizedFileURL == request.contextDirectory.standardizedFileURL)
        #expect(rebuilt.dockerfile.standardizedFileURL == request.dockerfile.standardizedFileURL)
        #expect(rebuilt.buildArgs == request.buildArgs)
        #expect(rebuilt.labels == request.labels)
        #expect(rebuilt.platforms == request.platforms)
        #expect(rebuilt.target == request.target)
        #expect(rebuilt.noCache && rebuilt.pull)
        #expect(rebuilt.secrets["token"]?.standardizedFileURL == secret.standardizedFileURL)
        #expect(ContainersViewModel.shortReference(rebuilt.tag) == "web-app:dev")
    }
}

// MARK: - More run options

@Suite("Advanced run options")
struct AdvancedRunOptionsTests {

    @Test("Advanced fields become flags")
    func flags() throws {
        let envFile = FileManager.default.temporaryDirectory.appending(path: "run-\(UUID()).env")
        try Data("A=1\n".utf8).write(to: envFile)
        defer { try? FileManager.default.removeItem(at: envFile) }

        var draft = ContainerRunDraft(image: "nginx:latest")
        draft.startAfterCreate = false
        draft.envFiles = ShellWords.quoted(envFile.path(percentEncoded: false))
        draft.networkAliases = "web, www"
        draft.tmpfs = "/tmp /run:size=64m"
        draft.shmSize = "128M"
        draft.dnsServers = "1.1.1.1 9.9.9.9"
        draft.dnsSearchDomains = "example.test"
        draft.dnsOptions = "ndots:2"
        draft.capAdd = "net_admin"
        draft.capDrop = "ALL"
        draft.ulimits = "nofile=1024:4096"
        draft.kernelArgs = "quiet"
        #expect(draft.hasAdvancedOptions)

        let request = try draft.request().get()
        #expect(!request.startAfterCreate)
        #expect(request.envFiles == [envFile.path(percentEncoded: false)])
        #expect(request.networkSpecs == ["default,alias=web,alias=www"])
        #expect(request.tmpfs == ["/tmp", "/run:size=64m"])
        #expect(request.shmSize == "128M")
        #expect(request.dnsServers == ["1.1.1.1", "9.9.9.9"])
        #expect(request.capAdd == ["NET_ADMIN"])
        #expect(request.capDrop == ["ALL"])
        #expect(request.ulimits == ["nofile=1024:4096"])
        #expect(request.kernelArgs == ["quiet"])

        let line = request.commandLine
        #expect(line.hasPrefix("container create --name nginx"))
        #expect(line.contains("--network default,alias=web,alias=www"))
        #expect(line.contains("--tmpfs /run:size=64m"))
        #expect(line.contains("--dns 9.9.9.9"))
        #expect(line.contains("--cap-add NET_ADMIN"))
        #expect(line.contains("--ulimit nofile=1024:4096"))
        #expect(line.contains("--kernel-arg quiet"))
        #expect(line.hasSuffix("nginx:latest"))
    }

    @Test("Aliases go on the chosen network")
    func aliasesOnChosenNetwork() throws {
        var draft = ContainerRunDraft(image: "nginx:latest")
        draft.network = "backend"
        draft.networkAliases = "api"
        #expect(try draft.request().get().networkSpecs == ["backend,alias=api"])
    }

    @Test("No DNS drops the DNS settings")
    func noDNS() throws {
        var draft = ContainerRunDraft(image: "nginx:latest")
        draft.noDNS = true
        draft.dnsServers = "1.1.1.1"
        let request = try draft.request().get()
        #expect(request.noDNS && request.dnsServers.isEmpty)
        #expect(request.commandLine.contains("--no-dns"))
    }

    @Test("Bad advanced values are explained")
    func invalid() {
        let cases: [(WritableKeyPath<ContainerRunDraft, String>, String, ContainerRunDraftError)] = [
            (\.ulimits, "nofile", .invalidUlimit("nofile")),
            (\.tmpfs, "tmp", .invalidTmpfs("tmp")),
            (\.shmSize, "lots", .invalidShmSize("lots")),
            (\.networkAliases, "bad_alias", .invalidAlias("bad_alias")),
            (\.envFiles, "/no/such/file.env", .envFileNotFound("/no/such/file.env")),
            (\.kernelArgs, "'open", .unbalancedQuotes),
        ]
        for (field, value, error) in cases {
            var draft = ContainerRunDraft(image: "nginx:latest")
            draft[keyPath: field] = value
            #expect(draft.request() == .failure(error), "\(value)")
        }
    }

    @Test("Create without starting leaves the container stopped")
    @MainActor
    func createOnly() async throws {
        let (model, _) = makeModel()
        await model.refresh()
        var draft = ContainerRunDraft(image: "nginx:latest", existingNames: Set(model.containers.map(\.id)))
        draft.name = "created-only"
        draft.startAfterCreate = false
        let id = try #require(await model.runContainer(try draft.request().get()))
        #expect(model.containers.first { $0.id == id }?.state == .stopped)
    }
}

// MARK: - System page

@Suite("System page")
@MainActor
struct SystemPageTests {

    @Test("Log lines are read from log show's ndjson, skipping what isn't an event")
    func parsesLog() {
        let output = """
            Filtering the log data using "subsystem == \\"com.apple.container\\""
            {"messageType":"Error","category":"ImagesHelper","processImagePath":"\\/opt\\/homebrew\\/bin\\/container-core-images","timestamp":"2026-12-12 02:59:52.838769+0100","eventMessage":"xpc client handler connection error"}
            {"messageType":"Default","category":"","processImagePath":"\\/usr\\/local\\/bin\\/container-apiserver","timestamp":"2026-12-12 03:00:01.000000+0100","eventMessage":"container web started"}
            {"count":2,"finished":1}
            """
        let entries = SystemLogParser.parse(output)
        #expect(entries.map(\.process) == ["container-core-images", "container-apiserver"])
        #expect(entries.map(\.isError) == [true, false])
        #expect(entries[1].message == "container web started")
        #expect(entries[0].date != nil)
    }

    @Test("Only the newest entries are kept")
    func limit() {
        let line = #"{"messageType":"Default","eventMessage":"x"}"#
        let output = Array(repeating: line, count: SystemLogParser.entryLimit + 5).joined(separator: "\n")
        #expect(SystemLogParser.parse(output).count == SystemLogParser.entryLimit)
    }

    @Test("Closed connections don't push other entries out")
    func closedConnections() {
        let closed = #"{"messageType":"Error","eventMessage":"xpc client handler connection error [error=Connection invalid]"}"#
        let interrupted = #"{"messageType":"Error","eventMessage":"xpc client handler connection error [error=Connection interrupted]"}"#
        let real = #"{"messageType":"Error","eventMessage":"route handler threw an error"}"#
        let lines = [real, interrupted] + Array(repeating: closed, count: SystemLogParser.entryLimit + 5)
        let entries = SystemLogParser.parse(lines.joined(separator: "\n"))
        #expect(entries.count == SystemLogParser.entryLimit + 2)
        #expect(entries.prefix(2).map(\.id) == [0, 1])
        #expect(entries.filter { !$0.isClosedConnection }.count == 2)
        #expect(entries.map(\.id) == entries.map(\.id).sorted())
    }

    @Test("Details load while the system runs and clear when it doesn't")
    func info() async {
        let (model, _) = makeModel()
        await model.refresh()
        await model.loadSystemInfo()
        #expect(model.systemInfo?.kernelVersion != nil)
        #expect(model.systemInfo?.properties.contains("[vminit]") == true)

        model.systemStatus = .stopped
        await model.loadSystemInfo()
        #expect(model.systemInfo == nil)

        await model.loadSystemLogs()
        #expect(!model.systemLogEntries.isEmpty)
        #expect(model.systemLogError == nil)
    }

    @Test("The System page is in the sidebar with no count")
    func sidebar() async {
        let (model, _) = makeModel()
        await model.refresh()
        #expect(SidebarGroup.runtime.sections == [.system])
        #expect(model.count(of: .system) == 0)
        model.sidebarSelection = .system
        #expect(model.filteredContainers.isEmpty)
    }
}

// MARK: - Shortcuts actions

@Suite("Container Shortcuts actions")
@MainActor
struct ContainerIntentTests {

    @Test("Start and stop act on the named container")
    func startStop() async throws {
        let (model, _) = makeModel()
        await model.refresh()
        let running = try #require(model.runningContainers.first)
        let report = try await StartContainerIntent.outcome(on: running.id, in: model) { model, summary in
            await model.stop(summary)
            return "Stopped \(summary.id)."
        }
        #expect(report == "Stopped \(running.id).")
        #expect(model.containers.first { $0.id == running.id }?.state != .running)
    }

    @Test("An unknown container or a stopped system is an error")
    func errors() async throws {
        let (model, _) = makeModel()
        await model.refresh()
        await #expect(throws: ContainerIntentError.self) {
            _ = try await StartContainerIntent.outcome(on: "no-such-container", in: model) { _, _ in "" }
        }
        model.systemStatus = .stopped
        let id = try #require(model.containers.first?.id)
        await #expect(throws: ContainerIntentError.self) {
            _ = try await StartContainerIntent.outcome(on: id, in: model) { _, _ in "" }
        }
    }

    @Test("Spotlight entities carry the name and image")
    func entity() async throws {
        let (model, _) = makeModel()
        await model.refresh()
        let container = try #require(model.containers.first)
        let entity = ContainerEntity(container)
        #expect(entity.id == container.id)
        #expect(entity.image == container.image)
        // Off unless turned on at launch.
        model.updateSpotlightIndex()
        #expect(model.spotlightIndexed == nil)
    }
}
