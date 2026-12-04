import Foundation
import Testing
@testable import ContainerApp

@Suite("Prune preview")
struct PrunePreviewTests {

    @Test("The total adds up the measured sizes and flags unmeasured ones")
    func totals() {
        let preview = PrunePreview(kind: .stoppedContainers, candidates: [
            PruneCandidate(id: "a", category: .containers, name: "a", detail: nil, sizeBytes: 1_000_000_000),
            PruneCandidate(id: "b", category: .containers, name: "b", detail: nil, sizeBytes: nil),
            PruneCandidate(id: "c", category: .containers, name: "c", detail: nil, sizeBytes: 500_000_000),
        ])
        #expect(preview.totalBytes == 1_500_000_000)
        #expect(preview.hasUnmeasuredSizes)
        #expect(!preview.isEmpty)
        #expect(PrunePreview(kind: .danglingImages, candidates: []).isEmpty)
    }

    @Test("Disk sizes read like Finder's")
    func diskSizeFormat() {
        #expect(DiskSizeFormat.bytes(0) == "0 B")
        // Decimal (1000-based) units like Finder; the separator follows the locale.
        #expect(DiskSizeFormat.bytes(4_572_000_000).hasSuffix(" GB"))
        #expect(DiskSizeFormat.bytes(4_572_000_000).hasPrefix("4"))
    }

    @Test("The prune summary names what was deleted and the space freed")
    func summary() {
        #expect(PruneResult(containers: 1, freedBytes: 3_160_000_000).summary
                == "Deleted 1 container and freed \(DiskSizeFormat.bytes(3_160_000_000))")
        #expect(PruneResult(containers: 2, images: 1, freedBytes: 4_572_000_000).summary
                == "Deleted 2 containers and 1 image and freed \(DiskSizeFormat.bytes(4_572_000_000))")
        #expect(PruneResult(containers: 2, volumes: 3, images: 1, freedBytes: 1).summary
                .hasPrefix("Deleted 2 containers, 3 volumes and 1 image and freed "))
        #expect(PruneResult().isEmpty)
    }

    @Test("Unchecking containers also keeps the volumes only they use")
    func including() {
        let preview = PrunePreview(kind: .everything, candidates: [
            PruneCandidate(id: "worker", category: .containers, name: "worker", detail: nil, sizeBytes: 10),
            PruneCandidate(id: "cache", category: .volumes, name: "cache", detail: nil, sizeBytes: 20, requires: ["worker"]),
            PruneCandidate(id: "old", category: .volumes, name: "old", detail: nil, sizeBytes: 30),
            PruneCandidate(id: "node", category: .images, name: "node", detail: nil, sizeBytes: 40),
        ])
        #expect(preview.categories == [.containers, .volumes, .images])
        #expect(preview.including(Set(PruneCategory.allCases)).totalBytes == 100)
        #expect(preview.including([.volumes, .images]).candidates.map(\.id) == ["old", "node"])
        #expect(preview.including([.containers]).candidates.map(\.id) == ["worker"])
    }

    @Test("Pruning deletes exactly the previewed containers and reports the space", .timeLimit(.minutes(1)))
    @MainActor
    func pruneContainers() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        await vm.refresh()
        let preview = try await vm.prunePreview(.stoppedContainers)
        #expect(Set(preview.candidates.map(\.name)) == ["worker", "old-migrate"])
        #expect(preview.totalBytes == 4_572_000_000)

        // Keep one stopped container out of the confirmed list: it must survive.
        let confirmed = PrunePreview(kind: .stoppedContainers, candidates: preview.candidates.filter { $0.name == "worker" })
        await vm.prune(confirmed)

        #expect(!vm.containers.contains { $0.name == "worker" })
        #expect(vm.containers.contains { $0.name == "old-migrate" })
        #expect(vm.pruneSummary == "Deleted 1 container and freed \(DiskSizeFormat.bytes(1_412_000_000))")
        #expect(vm.errorMessage == nil)
    }

    @Test("The image preview lists only dangling images no container uses", .timeLimit(.minutes(1)))
    @MainActor
    func danglingImages() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        let preview = try await vm.prunePreview(.danglingImages)
        #expect(preview.candidates.map(\.name) == ["node"])

        await vm.prune(preview)
        #expect(!vm.images.contains { $0.displayName == "node" })
        #expect(vm.images.contains { $0.displayName == "ubuntu" })
        #expect(vm.pruneSummary == "Deleted 1 image and freed \(DiskSizeFormat.bytes(389_500_000))")
    }

    @Test("The volume preview lists only volumes no container mounts", .timeLimit(.minutes(1)))
    @MainActor
    func unusedVolumes() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        let preview = try await vm.prunePreview(.unusedVolumes)
        #expect(Set(preview.candidates.map(\.name)) == ["uploads-backup", "7c1f0e5a-93b2-4d6e-a8f1-2b9c4e7d0a13"])

        await vm.prune(preview)
        #expect(Set(vm.volumes.map(\.name)) == ["pgdata", "redis-data", "worker-cache"])
        #expect(vm.pruneSummary?.hasPrefix("Deleted 2 volumes and freed ") == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("Pruning everything deletes stopped containers, then the volumes they freed, then images", .timeLimit(.minutes(1)))
    @MainActor
    func everything() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        let preview = try await vm.prunePreview(.everything)
        #expect(preview.categories == [.containers, .volumes, .images])
        let cache = try #require(preview.candidates.first { $0.id == "worker-cache" })
        #expect(cache.requires == ["d4e5f6a1b2c3"])
        #expect(!preview.candidates.contains { $0.id == "pgdata" })

        await vm.prune(preview)
        #expect(vm.containers.allSatisfy { $0.state == .running })
        #expect(Set(vm.volumes.map(\.name)) == ["pgdata", "redis-data"])
        #expect(!vm.images.contains { $0.displayName == "node" })
        #expect(vm.pruneSummary?.hasPrefix("Deleted 2 containers, 3 volumes and 1 image and freed ") == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("Keeping containers keeps their volumes too", .timeLimit(.minutes(1)))
    @MainActor
    func everythingWithoutContainers() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        let preview = try await vm.prunePreview(.everything).including([.volumes])
        await vm.prune(preview)
        #expect(vm.containers.contains { $0.name == "worker" })
        #expect(vm.volumes.contains { $0.name == "worker-cache" })
        #expect(!vm.volumes.contains { $0.name == "uploads-backup" })
    }

    @Test("Volumes are created, listed with their users, and refused deletion while in use", .timeLimit(.minutes(1)))
    @MainActor
    func volumeActions() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        await vm.refresh()
        #expect(vm.volumes.first { $0.name == "pgdata" }?.usedBy == ["b2c3d4e5f6a1"])

        #expect(await vm.createVolume(named: " scratch "))
        #expect(vm.selectedVolumeName == "scratch")
        #expect(vm.volumes.contains { $0.name == "scratch" && !$0.isInUse })

        let pgdata = try #require(vm.volumes.first { $0.name == "pgdata" })
        await vm.deleteVolume(pgdata)
        #expect(vm.errorMessage?.contains("in use") == true)
        #expect(vm.volumes.contains { $0.name == "pgdata" })

        await vm.deleteVolume(try #require(vm.volumes.first { $0.name == "scratch" }))
        #expect(!vm.volumes.contains { $0.name == "scratch" })
        #expect(vm.selectedVolumeName == nil)
    }
}
