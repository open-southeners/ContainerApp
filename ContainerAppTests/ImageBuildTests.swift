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

    @Test("Build arguments: blank values keep the default, keys are checked")
    func buildArgs() {
        let entries = [
            KeyValueEntry(key: "A", value: "1"), KeyValueEntry(), KeyValueEntry(key: " B ", value: "two words"),
            KeyValueEntry(key: "DEFAULTED"),
        ]
        #expect(ImageBuildDraft.buildArgPairs(entries) == ["A=1", "B=two words"])
        #expect(ImageBuildDraft.buildArgPairs([KeyValueEntry(value: "1")]) == nil)
        #expect(ImageBuildDraft.buildArgPairs([KeyValueEntry(key: "MY KEY", value: "1")]) == nil)
        #expect(ImageBuildDraft.buildArgPairs([]) == [])
        #expect(ImageBuildDraft.labelPairs([KeyValueEntry(key: "empty")]) == ["empty="])
    }

    @Test("A filled-in form makes a request")
    func request() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dockerfile = folder.appending(path: "Dockerfile")
        try "FROM alpine".write(to: dockerfile, atomically: true, encoding: .utf8)
        let secret = folder.appending(path: "token.txt")
        try "s3cret".write(to: secret, atomically: true, encoding: .utf8)

        var draft = ImageBuildDraft(dockerfile: dockerfile)
        #expect(draft.dockerfilePath == "Dockerfile")
        draft.buildForAMD64 = true
        draft.otherTags = [KeyValueEntry(key: "web:1.0"), KeyValueEntry(), KeyValueEntry(key: draft.tag)]
        draft.buildArgs = [KeyValueEntry(key: "VERSION", value: "2")]
        draft.labels = [KeyValueEntry(key: "team", value: "web")]
        draft.secrets = [KeyValueEntry(key: "token", value: "token.txt")]
        draft.target = "runtime"
        draft.noCache = true
        draft.pull = true
        let request = try draft.request().get()
        #expect(request.contextDirectory.standardizedFileURL == folder.standardizedFileURL)
        #expect(request.dockerfile.standardizedFileURL == dockerfile.standardizedFileURL)
        #expect(request.additionalTags == ["web:1.0"])
        #expect(request.platforms == ["linux/arm64", "linux/amd64"])
        #expect(request.buildArgs == ["VERSION=2"])
        #expect(request.labels == ["team=web"])
        #expect(request.secrets["token"]?.standardizedFileURL == secret.standardizedFileURL)
        #expect(request.target == "runtime")
        #expect(request.noCache)
        #expect(request.pull)
    }

    @Test("SSH forwarding needs an agent")
    func sshAgent() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dockerfile = folder.appending(path: "Dockerfile")
        try "FROM alpine".write(to: dockerfile, atomically: true, encoding: .utf8)
        var draft = ImageBuildDraft(dockerfile: dockerfile)
        draft.forwardSSHAgent = true
        #expect(draft.request(environment: [:]) == .failure(.noSSHAgent))
        #expect(try draft.request(environment: ["SSH_AUTH_SOCK": "/tmp/agent"]).get().forwardSSHAgent)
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
        draft.otherTags = [KeyValueEntry(key: "bad name")]
        #expect(draft.request() == .failure(.invalidOtherTag("bad name")))
        draft.otherTags = []
        draft.buildForARM64 = false
        #expect(draft.request() == .failure(.noPlatform))
        draft.buildForARM64 = true
        draft.buildArgs = [KeyValueEntry(value: "x")]
        #expect(draft.request() == .failure(.invalidBuildArgs))
        draft.buildArgs = []
        draft.labels = [KeyValueEntry(key: "a=b")]
        #expect(draft.request() == .failure(.invalidLabels))
        draft.labels = []
        draft.secrets = [KeyValueEntry(key: "token", value: "missing.txt")]
        #expect(draft.request() == .failure(.secretFileNotFound("token")))
        draft.secrets = []
        draft.target = "two words"
        #expect(draft.request() == .failure(.invalidTarget))
    }
}

@Suite("Dockerfile summary")
struct DockerfileSummaryTests {
    @Test("Stages, base images and ARGs")
    func parse() {
        let summary = DockerfileSummary.parse("""
            # syntax=docker/dockerfile:1
            ARG NODE_VERSION=22 \\
                REGISTRY="docker.io"
            FROM --platform=$BUILDPLATFORM node:${NODE_VERSION}-alpine AS build
            ARG APP_ENV
            ARG NODE_VERSION
            RUN npm ci
            from build as test
            FROM nginx:alpine
            ARG LABEL='hello world'
            """)
        #expect(summary.stages.count == 3)
        #expect(summary.stageNames == ["build", "test"])
        #expect(summary.baseImages == ["node:${NODE_VERSION}-alpine", "nginx:alpine"])
        #expect(summary.arguments.map(\.name) == ["NODE_VERSION", "REGISTRY", "APP_ENV", "LABEL"])
        #expect(summary.argument(named: "NODE_VERSION")?.defaultValue == "22")
        #expect(summary.argument(named: "REGISTRY")?.defaultValue == "docker.io")
        #expect(summary.argument(named: "APP_ENV")?.defaultValue == nil)
        #expect(summary.argument(named: "LABEL")?.defaultValue == "hello world")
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
