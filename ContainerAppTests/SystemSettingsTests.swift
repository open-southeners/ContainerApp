import ContainerPersistence
import Foundation
import SystemPackage
import Testing
@testable import ContainerApp

@Suite("Container system settings")
struct SystemSettingsTests {

    private let fileURL = URL(filePath: "/tmp/config.toml")

    /// Loads `toml` with the same loader the container system uses.
    private func load(_ toml: String) async throws -> ContainerSystemConfig {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "config.toml")
        try toml.write(to: file, atomically: true, encoding: .utf8)
        return try await ConfigurationLoader.load(configurationFiles: [FilePath(file.path(percentEncoded: false))])
    }

    @Test("Values set in config.toml are mapped, in bytes for memory sizes")
    func configuredValues() async throws {
        let config = try await load("""
            [container]
            cpus = 6
            memory = "2g"

            [container.dns]
            nameservers = ["1.1.1.1", "8.8.8.8"]
            searchDomains = ["corp.example"]

            [build]
            cpus = 3
            memory = "4096mb"
            rosetta = false

            [dns]
            domain = "test"

            [network]
            subnet = "192.168.100.0/24"

            [registry]
            domain = "ghcr.io"

            [machine]
            cpus = 2
            memory = "8g"
            homeMount = "ro"
            virtualization = true
            """)
        let settings = config.toSystemSettings(configFileURL: fileURL, configFileExists: true, hasUnappliedChanges: true)

        #expect(settings.containers.cpus == 6)
        #expect(settings.containers.memoryBytes == 2 << 30)
        #expect(settings.containers.nameservers == ["1.1.1.1", "8.8.8.8"])
        #expect(settings.containers.searchDomains == ["corp.example"])
        #expect(settings.containers.dnsOptions.isEmpty)
        #expect(settings.builder.cpus == 3)
        #expect(settings.builder.memoryBytes == 4 << 30)
        #expect(settings.builder.rosetta == false)
        #expect(settings.localDNSDomain == "test")
        #expect(settings.networkSubnet == "192.168.100.0/24")
        #expect(settings.networkSubnetV6 == nil)
        #expect(settings.registryDomain == "ghcr.io")
        #expect(settings.machines.cpus == 2)
        #expect(settings.machines.memoryBytes == 8 << 30)
        #expect(settings.machines.homeMount == .readOnly)
        #expect(settings.machines.nestedVirtualization)
        #expect(settings.hasUnappliedChanges)
    }

    @Test("An empty config.toml gives the built-in defaults")
    func defaults() async throws {
        let settings = try await load("").toSystemSettings(configFileURL: fileURL, configFileExists: false, hasUnappliedChanges: false)

        #expect(settings.containers.cpus == 4)
        #expect(settings.containers.memoryBytes == 1 << 30)
        #expect(settings.containers.nameservers.isEmpty)
        #expect(settings.builder.cpus == 2)
        #expect(settings.builder.memoryBytes == 2 << 30)
        #expect(settings.builder.rosetta)
        #expect(settings.localDNSDomain == nil)
        #expect(settings.networkSubnet == nil)
        #expect(settings.registryDomain == "docker.io")
        #expect(settings.machines.homeMount == .readWrite)
        #expect(!settings.configFileExists)
    }
}
