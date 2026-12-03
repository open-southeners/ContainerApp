import ContainerPersistence
import Foundation
import SystemPackage
import Testing
@testable import ContainerApp

@Suite("config.toml editing")
struct TOMLPatcherTests {

    @Test("Replaces an existing key and keeps everything else, comments included")
    func replacesKey() {
        let document = """
            # my settings
            [container]
            cpus = 4   # four is plenty
            memory = "1g"

            [build]
            cpus = 2

            """
        let result = TOMLPatcher.set("6", forKey: "cpus", inSection: "container", in: document)
        #expect(result == """
            # my settings
            [container]
            cpus = 6
            memory = "1g"

            [build]
            cpus = 2

            """)
    }

    @Test("Adds a missing key at the end of its table, before the blank line")
    func addsKeyToTable() {
        let document = "[container]\ncpus = 4\n\n[build]\ncpus = 2\n"
        let result = TOMLPatcher.set("\"2gb\"", forKey: "memory", inSection: "container", in: document)
        #expect(result == "[container]\ncpus = 4\nmemory = \"2gb\"\n\n[build]\ncpus = 2\n")
    }

    @Test("A subtable header ends the table, and isn't mistaken for it")
    func subtable() {
        let document = "[container]\ncpus = 4\n[container.dns]\ndomain = \"test\"\n"
        let result = TOMLPatcher.set("\"1gb\"", forKey: "memory", inSection: "container", in: document)
        #expect(result == "[container]\ncpus = 4\nmemory = \"1gb\"\n[container.dns]\ndomain = \"test\"\n")

        let nested = TOMLPatcher.set("\"x\"", forKey: "domain", inSection: "container.dns", in: document)
        #expect(nested == "[container]\ncpus = 4\n[container.dns]\ndomain = \"x\"\n")
    }

    @Test("Appends a missing table, and starts an empty file")
    func addsTable() {
        #expect(TOMLPatcher.set("true", forKey: "rosetta", inSection: "build", in: "") == "[build]\nrosetta = true\n")
        #expect(
            TOMLPatcher.set("true", forKey: "rosetta", inSection: "build", in: "[container]\ncpus = 4\n")
                == "[container]\ncpus = 4\n\n[build]\nrosetta = true\n"
        )
    }

    @Test("A key in another table or a comment isn't touched")
    func otherTables() {
        let document = "[build]\ncpus = 2\n[container]\n# cpus = 8\n"
        let result = TOMLPatcher.set("3", forKey: "cpus", inSection: "container", in: document)
        #expect(result == "[build]\ncpus = 2\n[container]\n# cpus = 8\ncpus = 3\n")
    }

    @Test("Memory is written as whole gigabytes when it can be, otherwise megabytes")
    func memorySizes() {
        #expect(SystemSettingEdit.memorySize(2 << 30) == "2gb")
        #expect(SystemSettingEdit.memorySize(1_536 << 20) == "1536mb")
        #expect(SystemSettingEdit.containerMemory(bytes: 512 << 20).tomlValue == "\"512mb\"")
        #expect(SystemSettingEdit.machineHomeMount(.readOnly).tomlValue == "\"ro\"")
        #expect(SystemSettingEdit.machineNestedVirtualization(true).tomlValue == "true")
    }

    @Test("Every edit, applied to an empty file, loads back with its value")
    func roundTrip() async throws {
        let edits: [SystemSettingEdit] = [
            .containerCPUs(3), .containerMemory(bytes: 1_536 << 20),
            .builderCPUs(5), .builderMemory(bytes: 4 << 30), .builderRosetta(false),
            .machineCPUs(2), .machineMemory(bytes: 8 << 30),
            .machineHomeMount(.none), .machineNestedVirtualization(true),
        ]
        let document = edits.reduce("") { TOMLPatcher.set($1.tomlValue, forKey: $1.key, inSection: $1.section, in: $0) }

        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "config.toml")
        try document.write(to: file, atomically: true, encoding: .utf8)

        let settings = try await ConfigurationLoader.load(configurationFiles: [FilePath(file.path(percentEncoded: false))])
            .toSystemSettings(configFileURL: file, configFileExists: true, hasUnappliedChanges: true)
        for edit in edits {
            #expect(edit.isApplied(in: settings), "\(edit) did not load back")
        }
    }
}
