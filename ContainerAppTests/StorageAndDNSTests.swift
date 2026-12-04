import ContainerAPIClient
import Foundation
import Testing
@testable import ContainerApp

@Suite("Local DNS domains")
struct LocalDNSDomainsTests {
    @Test("reads the domain line of a resolver file")
    func domainLine() {
        let text = "domain test\nsearch test\nnameserver 127.0.0.1\nport 2053\n"
        #expect(LocalDNSDomains.domain(inResolverFile: text) == "test")
        #expect(LocalDNSDomains.domain(inResolverFile: "nameserver 127.0.0.1\n") == nil)
    }

    @Test("lists only the container system's resolver files, sorted")
    func listsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "resolver-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "domain test\nnameserver 127.0.0.1\n".write(to: folder.appending(path: "containerization.test"), atomically: true, encoding: .utf8)
        try "domain dev.local\nnameserver 127.0.0.1\n".write(to: folder.appending(path: "containerization.dev.local"), atomically: true, encoding: .utf8)
        try "domain corp.example\nnameserver 10.0.0.1\n".write(to: folder.appending(path: "corp.example"), atomically: true, encoding: .utf8)

        #expect(LocalDNSDomains.list(in: folder) == ["dev.local", "test"])
    }

    @Test("a missing folder lists nothing")
    func missingFolder() {
        #expect(LocalDNSDomains.list(in: URL(filePath: "/nonexistent-\(UUID().uuidString)")).isEmpty)
    }

    @Test("accepts lowercase dotted labels only", arguments: [
        ("test", true), ("dev.local", true), ("my-app.test", true), ("a1", true),
        ("", false), ("Test", false), ("-test", false), ("test-", false), ("a..b", false),
        (".test", false), ("test.", false), ("te st", false), ("test;rm", false), ("'test'", false),
    ])
    func validation(domain: String, valid: Bool) {
        #expect(LocalDNSDomains.isValid(domain) == valid)
    }

    @Test("quotes administrator commands for the shell")
    func shellQuoting() {
        #expect(ContainerSystemCLI.shellQuoted("/usr/local/bin/container") == "'/usr/local/bin/container'")
        #expect(ContainerSystemCLI.shellQuoted("it's") == #"'it'\''s'"#)
    }

    @Test("keeps only the message of an osascript error")
    func osascriptError() {
        #expect(ContainerSystemCLI.cleanOSAScriptError("0:93: execution error: Error: domain already exists (1)") == "Error: domain already exists")
        #expect(ContainerSystemCLI.cleanOSAScriptError("something else") == "something else")
    }

    @Test("the default domain is saved under [dns]")
    func defaultDomainEdit() {
        let edit = SystemSettingEdit.localDNSDomain("test")
        #expect(edit.section == "dns")
        #expect(edit.key == "domain")
    }
}

@Suite("Disk usage")
struct DiskUsageTests {
    @Test("maps container system df and adds it up")
    func mapping() {
        let stats = DiskUsageStats(
            images: ResourceUsage(total: 7, active: 3, sizeInBytes: 4_000, reclaimable: 1_000),
            containers: ResourceUsage(total: 4, active: 2, sizeInBytes: 2_000, reclaimable: 2_000),
            volumes: ResourceUsage(total: 2, active: 1, sizeInBytes: 0, reclaimable: 0)
        )
        let summary = stats.toDiskUsageSummary(dataFolder: nil)
        #expect(summary.images == .init(count: 7, active: 3, sizeBytes: 4_000, reclaimableBytes: 1_000))
        #expect(summary.totalBytes == 6_000)
        #expect(summary.reclaimableBytes == 3_000)
        #expect(summary.images.reclaimableFraction == 0.25)
        #expect(summary.containers.reclaimableFraction == 1)
        #expect(summary.volumes.reclaimableFraction == 0)
    }

    @Test("the demo runtime reports what prune would free")
    func mock() async throws {
        let usage = try await MockContainerRuntime().diskUsage()
        #expect(usage.containers.reclaimableBytes > 0)
        #expect(usage.volumes.reclaimableBytes > 0)
        #expect(usage.reclaimableBytes <= usage.totalBytes)
    }
}
