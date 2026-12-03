import Foundation
import Testing
@testable import ContainerApp

@Suite("About window versions")
struct ComponentVersionsTests {

    @Test("Reads the version number from --version output")
    func versionOutput() {
        #expect(VersionParsing.version(fromVersionOutput: "container CLI version 1.7.1 (build: release, commit: unspeci)\n") == "1.7.1")
        #expect(VersionParsing.version(fromVersionOutput: "container-compose version 0.12.0\n") == "0.12.0")
        #expect(VersionParsing.version(fromVersionOutput: "something else") == nil)
        #expect(VersionParsing.version(fromVersionOutput: "version") == nil)
    }

    @Test("Reads an image's tag, not a registry port or a digest")
    func imageTags() {
        #expect(VersionParsing.tag(ofImageReference: "ghcr.io/apple/containerization/vminit:0.54.0") == "0.54.0")
        #expect(VersionParsing.tag(ofImageReference: "ghcr.io/apple/container-builder-shim/builder:0.13.3") == "0.13.3")
        #expect(VersionParsing.tag(ofImageReference: "localhost:5000/vminit") == nil)
        #expect(VersionParsing.tag(ofImageReference: "localhost:5000/vminit:1.0@sha256:abc") == "1.0")
        #expect(VersionParsing.tag(ofImageReference: "vminit@sha256:abc") == nil)
    }

    @Test("Reads the kernel version from its file name")
    func kernelVersion() {
        #expect(VersionParsing.kernelVersion(fromFileName: "vmlinux-6.18.15-186") == "6.18.15-186")
        #expect(VersionParsing.kernelVersion(fromFileName: "default.kernel-arm64") == nil)
        #expect(VersionParsing.kernelVersion(fromFileName: "vmlinux-") == nil)
    }

    @Test("Reads the linked packages' versions from third-party notices")
    func linkedFromNotices() {
        let notices = """
            ------------------------------------------------------------------------------
            container 1.7.1
            ------------------------------------------------------------------------------

            https://github.com/apple/container — version 1.7.1
            License: Apache-2.0

            https://github.com/apple/containerization — version 0.54.0
            https://github.com/apple/swift-argument-parser — version 1.5.0
            """
        #expect(LinkedPackageVersions.parse(notices: notices)
            == LinkedPackageVersions(containerClient: "1.7.1", containerization: "0.54.0"))
    }

    @Test("The bundled notices name the apple/container version project.yml pins")
    func bundledNoticesMatchPin() throws {
        // Unit tests run inside the app, so the main bundle is the app.
        let linked = LinkedPackageVersions.load(bundle: .main)
        let projectYML = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "project.yml")
        let text = try String(contentsOf: projectYML, encoding: .utf8)
        let pinned = text.firstMatch(of: #/url: https://github.com/apple/container\.git\s+exactVersion: (\S+)/#)
        let pin = try #require(pinned).1
        #expect(linked.containerClient == String(pin))
        #expect(linked.containerization != nil)
    }
}
