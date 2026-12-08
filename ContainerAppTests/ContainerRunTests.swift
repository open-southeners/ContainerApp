import Foundation
import Testing
@testable import ContainerApp

@Suite("Shell words")
struct ShellWordsTests {

    @Test("Splits like a shell", arguments: [
        ("", []),
        ("nginx -g 'daemon off;'", ["nginx", "-g", "daemon off;"]),
        (#"sh -c "echo \"hi\" && sleep 1""#, ["sh", "-c", #"echo "hi" && sleep 1"#]),
        (#"a\ b  c"#, ["a b", "c"]),
        ("'' x", ["", "x"]),
    ])
    func split(_ text: String, words: [String]) {
        #expect(ShellWords.split(text) == words)
    }

    @Test("An open quote or trailing backslash isn't a command", arguments: ["echo 'hi", #"echo "hi"#, #"echo \"#])
    func unbalanced(_ text: String) {
        #expect(ShellWords.split(text) == nil)
    }

    @Test("Quoting round-trips")
    func quoting() {
        #expect(ShellWords.quoted("nginx:latest") == "nginx:latest")
        #expect(ShellWords.quoted("daemon off;") == "'daemon off;'")
        #expect(ShellWords.quoted("it's") == #"'it'\''s'"#)
        #expect(ShellWords.quoted("") == "''")
        let words = ["sh", "-c", "echo 'a b' && ls"]
        #expect(ShellWords.split(words.map(ShellWords.quoted).joined(separator: " ")) == words)
    }
}

@Suite("Run Container form")
struct ContainerRunDraftTests {

    @Test("Names suggested from the image", arguments: [
        ("nginx:latest", "nginx"),
        ("ghcr.io/owner/web-app:1.2", "web-app"),
        ("localhost:5000/api@sha256:abc", "api"),
        ("redis", "redis"),
        ("x", ""), // too short for a container name
    ])
    func suggestedName(_ image: String, name: String) {
        #expect(ContainerRunDraft.suggestedName(for: image) == name)
    }

    @Test("A suggested name already in use is left out")
    func nameInUse() {
        #expect(ContainerRunDraft(image: "nginx:latest").name == "nginx")
        #expect(ContainerRunDraft(image: "nginx:latest", existingNames: ["nginx"]).name.isEmpty)
    }

    @Test("Port rows", arguments: [
        ("8080", "80", "8080:80"),
        ("127.0.0.1:8080", "80", "127.0.0.1:8080:80"),
        ("5353", "53/udp", "5353:53/udp"),
        ("8000-8010", "8000-8010", "8000-8010:8000-8010"),
    ])
    func ports(host: String, container: String, spec: String) {
        #expect(ContainerRunDraft.portSpec(host: host, container: container) == spec)
    }

    @Test("Bad port rows", arguments: [("", "80"), ("8080", ""), ("http", "80"), ("8080", "80/sctp"), ("70000", "80")])
    func badPorts(host: String, container: String) {
        #expect(ContainerRunDraft.portSpec(host: host, container: container) == nil)
    }

    @Test("Mount rows: folders are expanded and must exist, names are volumes")
    func mounts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "run-draft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.path(percentEncoded: false)

        #expect(try ContainerRunDraft.volumeSpec(source: path, target: "/src:ro").get() == "\(path):/src:ro")
        #expect(try ContainerRunDraft.volumeSpec(source: "pgdata", target: "/var/lib/postgresql").get()
                == "pgdata:/var/lib/postgresql")
        #expect(try ContainerRunDraft.volumeSpec(source: "", target: "/cache").get() == "/cache")
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        #expect(try ContainerRunDraft.volumeSpec(source: "~", target: "/home").get().hasPrefix(home.hasSuffix("/") ? String(home.dropLast()) : home))
        #expect(throws: ContainerRunDraftError.mountSourceNotFound("/no/such/folder")) {
            try ContainerRunDraft.volumeSpec(source: "/no/such/folder", target: "/x").get()
        }
        #expect(throws: ContainerRunDraftError.invalidMount("pgdata")) {
            try ContainerRunDraft.volumeSpec(source: "pgdata", target: "relative").get()
        }
    }

    @Test("A filled-in form makes a request and its command line")
    func request() throws {
        var draft = ContainerRunDraft(image: " nginx:latest ")
        draft.command = "nginx -g 'daemon off;'"
        draft.environment = [KeyValueEntry(key: "MODE", value: "dev"), KeyValueEntry()]
        draft.ports = [KeyValueEntry(key: "8080", value: "80")]
        draft.mounts = [KeyValueEntry(key: "html", value: "/usr/share/nginx/html:ro")]
        draft.network = "backend"
        draft.customResources = true
        draft.cpus = 2
        draft.memoryBytes = 2 << 30
        draft.removeWhenStopped = true

        let request = try draft.request().get()
        #expect(request.image == "nginx:latest")
        #expect(request.name == "nginx")
        #expect(request.arguments == ["nginx", "-g", "daemon off;"])
        #expect(request.environment == ["MODE=dev"])
        #expect(request.publishedPorts == ["8080:80"])
        #expect(request.volumes == ["html:/usr/share/nginx/html:ro"])
        #expect(request.networks == ["backend"])
        #expect(request.cpus == 2)
        #expect(request.memory == "2048M")
        #expect(request.entrypoint == nil && request.user == nil && request.platform == nil)
        #expect(request.commandLine == """
            container run -d --name nginx -c 2 -m 2048M -e MODE=dev -p 8080:80 \
            -v html:/usr/share/nginx/html:ro --network backend --rm nginx:latest nginx -g 'daemon off;'
            """)
    }

    @Test("Without custom resources the system's defaults apply")
    func defaultResources() throws {
        var draft = ContainerRunDraft(image: "alpine")
        draft.cpus = 8
        let request = try draft.request().get()
        #expect(request.cpus == nil && request.memory == nil)
        #expect(request.commandLine == "container run -d --name alpine alpine")
    }

    @Test("Bad fields say what's wrong")
    func errors() {
        func error(_ edit: (inout ContainerRunDraft) -> Void, existing: Set<String> = [], environment: [String: String] = [:]) -> ContainerRunDraftError? {
            var draft = ContainerRunDraft(image: "alpine")
            edit(&draft)
            if case .failure(let error) = draft.request(existingNames: existing, environment: environment) { return error }
            return nil
        }
        #expect(error { $0.image = "" } == .missingImage)
        #expect(error { $0.image = "two words" } == .invalidImage)
        #expect(error { $0.name = "-bad" } == .invalidName)
        #expect(error({ _ in }, existing: ["alpine"]) == .nameInUse("alpine"))
        #expect(error { $0.command = "echo 'hi" } == .unbalancedQuotes)
        #expect(error { $0.environment = [KeyValueEntry(key: "", value: "x")] } == .invalidEnvironment)
        #expect(error { $0.labels = [KeyValueEntry(key: "a b", value: "x")] } == .invalidLabels)
        #expect(error { $0.ports = [KeyValueEntry(key: "web", value: "80")] } == .invalidPort("web"))
        #expect(error { $0.forwardSSHAgent = true } == .noSSHAgent)
        #expect(error({ $0.forwardSSHAgent = true }, environment: ["SSH_AUTH_SOCK": "/tmp/agent"]) == nil)
        #expect(error { $0.name = "" } == nil) // the system picks a name
    }
}

@MainActor
@Suite("Running a container")
struct RunContainerActionTests {

    private func makeModel() async throws -> ContainersViewModel {
        let suiteName = "com.opensoutheners.ContainerAppTests.RunContainerActionTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        let mock = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: mock,
            composeRuntime: MockComposeRuntime(containerRuntime: mock),
            composeStore: ComposeProjectStore(defaults: try #require(UserDefaults(suiteName: suiteName)))
        )
        await model.refresh()
        return model
    }

    @Test("Opening from an image fills the form in")
    func openFromImage() async throws {
        let model = try await makeModel()
        model.openRunSheet(image: "docker.io/library/caddy:2")
        #expect(model.isRunSheetPresented)
        #expect(model.runDraft.image == "caddy:2")
        #expect(model.runDraft.name == "caddy")
    }

    @Test("A run adds the container, selects it and clears the form")
    func run() async throws {
        let model = try await makeModel()
        model.sidebarSelection = .images
        model.openRunSheet(image: "caddy:2")
        model.runDraft.ports = [KeyValueEntry(key: "8443", value: "443")]
        let request = try model.runDraft.request(existingNames: Set(model.containers.map(\.id))).get()

        let id = await model.runContainer(request)

        #expect(id == "caddy")
        #expect(model.containerLaunch == nil)
        #expect(!model.isRunSheetPresented)
        #expect(model.runDraft == ContainerRunDraft())
        #expect(model.sidebarSelection == .all)
        #expect(model.selectedContainerID == "caddy")
        let container = try #require(model.containers.first { $0.id == "caddy" })
        #expect(container.state == .running)
        #expect(container.ports == "0.0.0.0:8443->443/tcp")
        #expect(model.images.contains { $0.reference == "docker.io/library/caddy:2" })
    }

    @Test("A failed run keeps the sheet open with the reason")
    func failure() async throws {
        let model = try await makeModel()
        model.openRunSheet(image: "missing/app:1")
        let request = try model.runDraft.request().get()

        let id = await model.runContainer(request)

        #expect(id == nil)
        #expect(model.isRunSheetPresented)
        #expect(model.runError != nil)
        #expect(model.runDraft.image == "missing/app:1")
        #expect(model.errorMessage == nil)
    }
}
