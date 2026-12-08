import Foundation
import Testing
@testable import ContainerApp

@Suite("Dockerfile names")
struct DockerfileNameTests {
    @Test("Recognised names", arguments: [
        "Dockerfile", "dockerfile", "Containerfile", "Dockerfile.dev", "Containerfile.prod",
        "api.dockerfile", "web.Containerfile",
    ])
    func matches(name: String) {
        #expect(DockerfileName.matches(name))
    }

    @Test("Other names", arguments: [
        "Dockerfile.", ".dockerfile", "Dockerfiles", "compose.yaml", "README.md", "MyDockerfile",
    ])
    func doesNotMatch(name: String) {
        #expect(!DockerfileName.matches(name))
    }
}

@Suite("Build Image form")
struct ImageBuildDraftTests {
    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "ImageBuildDraftTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Suggested names come from the folder and the Dockerfile's name")
    func suggestedTags() {
        #expect(ImageBuildDraft.suggestedTag(dockerfileName: "Dockerfile", folderName: "web") == "web:latest")
        #expect(ImageBuildDraft.suggestedTag(dockerfileName: "Dockerfile.dev", folderName: "Web App") == "web-app:dev")
        #expect(ImageBuildDraft.suggestedTag(dockerfileName: "api.dockerfile", folderName: "services") == "api:latest")
        #expect(ImageBuildDraft.suggestedTag(dockerfileName: "Containerfile", folderName: "_") == "image:latest")
    }

    @Test("Build arguments are KEY=value lines")
    func buildArgs() {
        #expect(ImageBuildDraft.parseBuildArgs("A=1\n\n  B=two words  \nHOST_ONLY") == ["A=1", "B=two words", "HOST_ONLY"])
        #expect(ImageBuildDraft.parseBuildArgs("=1") == nil)
        #expect(ImageBuildDraft.parseBuildArgs("MY KEY=1") == nil)
        #expect(ImageBuildDraft.parseBuildArgs("") == [])
    }

    @Test("A filled-in form makes a request")
    func request() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dockerfile = folder.appending(path: "Dockerfile")
        try "FROM alpine".write(to: dockerfile, atomically: true, encoding: .utf8)

        var draft = ImageBuildDraft(dockerfile: dockerfile)
        draft.platform = .both
        draft.buildArgs = "VERSION=2"
        draft.target = "runtime"
        draft.noCache = true
        let request = try draft.request().get()
        #expect(request.contextDirectory.standardizedFileURL == folder.standardizedFileURL)
        #expect(request.dockerfile.standardizedFileURL == dockerfile.standardizedFileURL)
        #expect(request.platforms == ["linux/arm64", "linux/amd64"])
        #expect(request.buildArgs == ["VERSION=2"])
        #expect(request.target == "runtime")
        #expect(request.noCache)
    }

    @Test("An empty Dockerfile field uses the folder's Dockerfile; a relative one is in the folder")
    func dockerfileLookup() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        var draft = ImageBuildDraft()
        draft.contextPath = folder.path(percentEncoded: false)
        draft.tag = "app:1"
        #expect(draft.request() == .failure(.noDefaultDockerfile))

        try "FROM alpine".write(to: folder.appending(path: "Containerfile"), atomically: true, encoding: .utf8)
        #expect(try draft.request().get().dockerfile.lastPathComponent == "Containerfile")

        draft.dockerfilePath = "docker/prod.dockerfile"
        #expect(draft.request() == .failure(.dockerfileNotFound))
        try FileManager.default.createDirectory(at: folder.appending(path: "docker"), withIntermediateDirectories: true)
        try "FROM alpine".write(to: folder.appending(path: "docker/prod.dockerfile"), atomically: true, encoding: .utf8)
        #expect(try draft.request().get().dockerfile.lastPathComponent == "prod.dockerfile")
    }

    @Test("Bad fields say what's wrong")
    func errors() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        try "FROM alpine".write(to: folder.appending(path: "Dockerfile"), atomically: true, encoding: .utf8)
        var draft = ImageBuildDraft()
        #expect(draft.request() == .failure(.missingContext))
        draft.contextPath = folder.appending(path: "missing").path(percentEncoded: false)
        #expect(draft.request() == .failure(.contextNotFound))
        draft.contextPath = folder.path(percentEncoded: false)
        draft.tag = "my app"
        #expect(draft.request() == .failure(.invalidTag))
        draft.tag = "app@sha256:abc"
        #expect(draft.request() == .failure(.invalidTag))
        draft.tag = "app"
        draft.buildArgs = "=x"
        #expect(draft.request() == .failure(.invalidBuildArgs))
        draft.buildArgs = ""
        draft.target = "two words"
        #expect(draft.request() == .failure(.invalidTarget))
    }
}

@Suite("Build output")
struct BuildOutputScreenTests {
    private func screen(_ chunks: String...) -> BuildOutputScreen {
        var screen = BuildOutputScreen()
        for chunk in chunks { screen.feed(Data(chunk.utf8)) }
        return screen
    }

    @Test("Plain lines pass through")
    func plain() {
        #expect(screen("one\ntwo\n").text == "one\ntwo")
        #expect(screen("a\r\nb\r\n").text == "a\nb")
        #expect(screen("\n\nfirst\n").text == "first")
    }

    @Test("Redrawn blocks replace what they cover, colours dropped")
    func redraw() {
        let first = "\u{1B}[?25l[+] Building 0.1s (1/2)\r\n\u{1B}[34m => step one  0.1s\r\n\u{1B}[0m\u{1B}[?25h"
        let second = "\u{1B}[1A\u{1B}[1A\u{1B}[0G\u{1B}[?25l[+] Building 0.2s (2/2) FINISHED\r\n"
            + "\u{1B}[34m => step one  0.1s\r\n\u{1B}[0m => step two  0.1s\r\n"
        #expect(screen(first, second).text == "[+] Building 0.2s (2/2) FINISHED\n => step one  0.1s\n => step two  0.1s")
    }

    @Test("Erase to end of line and a carriage return rewrite progress lines")
    func eraseLine() {
        #expect(screen("Pulling 10%\u{1B}[K\rPulling 100%\u{1B}[K\r\n").text == "Pulling 100%")
        #expect(screen("abcdef\r\u{1B}[3Gxy\u{1B}[K").text == "abxy")
    }

    @Test("Sequences and characters split across chunks still apply")
    func splitChunks() {
        #expect(screen("one\n\u{1B}[", "1Atwo\u{1B}[K\n").text == "two")
        let bytes = Array("é".utf8)
        var split = BuildOutputScreen()
        split.feed(Data([UInt8(ascii: "x"), bytes[0]]))
        split.feed(Data([bytes[1]]))
        #expect(split.text == "xé")
    }

    @Test("Old lines are dropped past the limit")
    func limit() {
        var big = BuildOutputScreen()
        big.feed(Data(String(repeating: "line\n", count: BuildOutputScreen.maxLines + 10).utf8))
        #expect(big.lines.count <= BuildOutputScreen.maxLines)
    }
}
