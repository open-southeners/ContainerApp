import Foundation
import Testing
@testable import ContainerApp

@Suite("Prune preview")
struct PrunePreviewTests {

    @Test("The total adds up the measured sizes and flags unmeasured ones")
    func totals() {
        let preview = PrunePreview(kind: .stoppedContainers, candidates: [
            PruneCandidate(id: "a", name: "a", detail: nil, sizeBytes: 1_000_000_000),
            PruneCandidate(id: "b", name: "b", detail: nil, sizeBytes: nil),
            PruneCandidate(id: "c", name: "c", detail: nil, sizeBytes: 500_000_000),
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

    @Test("The container prune summary names the count and the space freed")
    func containerSummary() {
        #expect(ContainersViewModel.containerPruneSummary(deleted: 1, freedBytes: 3_160_000_000)
                == "Deleted 1 container and freed \(DiskSizeFormat.bytes(3_160_000_000))")
        #expect(ContainersViewModel.containerPruneSummary(deleted: 2, freedBytes: 4_572_000_000)
                == "Deleted 2 containers and freed \(DiskSizeFormat.bytes(4_572_000_000))")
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
        #expect(vm.pruneSummary?.hasPrefix("Reclaimed") == true)
    }
}
