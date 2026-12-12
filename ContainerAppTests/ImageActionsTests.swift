import Foundation
import Testing
@testable import ContainerApp

@Suite("Image transfer progress")
struct ImageTransferProgressTests {

    @Test("Bytes count first, and a new step starts from zero")
    func appliesEvents() {
        var progress = ImageTransferProgress()
        #expect(progress.fraction == nil)
        #expect(progress.detail == nil)

        progress.apply([.description("Fetching image"), .addTotalSize(100), .addSize(25), .addSize(25)])
        #expect(progress.step == "Fetching image")
        #expect(progress.fraction == 0.5)

        progress.apply([.setTotalItems(4), .setItems(1)])
        #expect(progress.fraction == 0.5) // bytes still win

        progress.apply([.description("Unpacking image"), .setTotalItems(4), .addItems(3)])
        #expect(progress.completedBytes == 0 && progress.totalBytes == 0)
        #expect(progress.fraction == 0.75)
        #expect(progress.detail == "3 of 4")
    }

    @Test("Repeating the current step keeps its counters, and the fraction never passes 1")
    func sameStepAndClamp() {
        var progress = ImageTransferProgress()
        progress.apply([.description("Pushing"), .setTotalItems(2), .setItems(1)])
        progress.apply([.description("Pushing"), .addItems(5)])
        #expect(progress.completedItems == 6)
        #expect(progress.fraction == 1)
    }
}

@Suite("Image reference input")
struct ImageReferenceInputTests {

    @Test("Plausible references", arguments: [
        "nginx", "nginx:latest", " alpine:3 ", "ghcr.io/owner/app:1.0",
        "localhost:5000/app", "redis@sha256:abc123",
    ])
    func accepts(_ reference: String) {
        #expect(ImageReferenceInput.isPlausible(reference))
    }

    @Test("Rejected references", arguments: [
        "", "   ", "-rm", "two words", "a@b@c", String(repeating: "a", count: 513),
    ])
    func rejects(_ reference: String) {
        #expect(!ImageReferenceInput.isPlausible(reference))
    }

    @Test("Docker Hub prefixes are shortened as the table shows names")
    func shortReference() {
        #expect(ContainersViewModel.shortReference("docker.io/library/nginx:latest") == "nginx:latest")
        #expect(ContainersViewModel.shortReference("docker.io/grafana/grafana:11") == "grafana/grafana:11")
        #expect(ContainersViewModel.shortReference("ghcr.io/owner/app:1.0") == "ghcr.io/owner/app:1.0")
    }

    @Test("The mock runtime normalizes like the container system")
    func normalizedReference() {
        #expect(MockContainerRuntime.normalizedReference("alpine") == "docker.io/library/alpine:latest")
        #expect(MockContainerRuntime.normalizedReference("grafana/grafana:11") == "docker.io/grafana/grafana:11")
        #expect(MockContainerRuntime.normalizedReference("localhost:5000/app") == "localhost:5000/app:latest")
        #expect(MockContainerRuntime.normalizedReference("ghcr.io/o/app@sha256:ab") == "ghcr.io/o/app@sha256:ab")
    }

    @Test("Saved archives get a file-safe name")
    @MainActor
    func suggestedArchiveName() {
        let image = ImageSummary(
            id: "ghcr.io/owner/app:1.0", reference: "ghcr.io/owner/app:1.0", displayName: "ghcr.io/owner/app",
            tag: "1.0", digestShort: "0123456789ab", createdAt: nil, sizeBytes: nil, architectures: []
        )
        #expect(ImageArchivePanel.suggestedName(for: [image]) == "ghcr.io_owner_app_1.0.tar")
        #expect(ImageArchivePanel.suggestedName(for: [image, image]) == "images.tar")
    }
}

@MainActor
@Suite("Image actions in the view model")
struct ImageActionsViewModelTests {

    private func makeModel() -> ContainersViewModel {
        ContainersViewModel(runtime: MockContainerRuntime())
    }

    @Test("Pull adds the image, selects it and clears the transfer")
    func pull() async {
        let model = makeModel()
        let ok = await model.pullImage(reference: "  caddy:2 ")
        #expect(ok)
        #expect(model.imageTransfer == nil)
        #expect(model.imageActionResult == "Pulled caddy:2")
        #expect(model.images.contains { $0.reference == "docker.io/library/caddy:2" })
        #expect(model.selectedImageID == "docker.io/library/caddy:2")
    }

    @Test("A reference that isn't one is refused before the runtime sees it")
    func pullRejectsInput() async {
        let model = makeModel()
        let ok = await model.pullImage(reference: "not a reference")
        #expect(!ok)
        #expect(model.errorMessage != nil)
        #expect(model.imageActionResult == nil)
    }

    @Test("A failed pull shows the error and ends the transfer")
    func pullFails() async {
        let model = makeModel()
        let ok = await model.pullImage(reference: "missing/thing")
        #expect(!ok)
        #expect(model.imageTransfer == nil)
        #expect(model.errorMessage != nil)
    }

    @Test("Tag adds a second name with the same digest")
    func tag() async throws {
        let model = makeModel()
        await model.refresh()
        let source = try #require(model.images.first)
        let ok = await model.tagImage(source, as: "registry.local/app:1.0")
        #expect(ok)
        let tagged = try #require(model.images.first { $0.reference == "registry.local/app:1.0" })
        #expect(tagged.digestShort == source.digestShort)
        #expect(model.images.contains { $0.reference == source.reference })
        #expect(model.selectedImageID == tagged.id)
    }

    @Test("Push reports the pushed image")
    func push() async throws {
        let model = makeModel()
        await model.refresh()
        let image = try #require(model.images.first)
        #expect(await model.pushImage(image))
        #expect(model.imageActionResult == "Pushed \(ContainersViewModel.shortReference(image.reference))")
    }

    @Test("Saved images load back from the same archive")
    func saveThenLoad() async throws {
        let model = makeModel()
        await model.refresh()
        let image = try #require(model.images.first)
        let url = URL(fileURLWithPath: "/tmp/mock-images.tar")

        #expect(await model.saveImages([image], to: url))
        #expect(model.imageActionResult?.hasPrefix("Saved ") == true)

        #expect(await model.loadImages(from: url))
        #expect(model.imageActionResult == "Loaded \(ContainersViewModel.shortReference(image.reference))")
        #expect(model.selectedImageID == image.id)
    }

    @Test("Loading something that isn't an archive shows an error")
    func loadFails() async {
        let model = makeModel()
        #expect(!(await model.loadImages(from: URL(fileURLWithPath: "/tmp/not-an-archive.tar"))))
        #expect(model.errorMessage?.contains("isn't an image archive") == true)
    }

    @Test("Prune all unused deletes tagged images no container uses, and keeps the used ones")
    func pruneAllUnused() async throws {
        let model = makeModel()
        await model.refresh()
        let used = Set(model.containers.compactMap(\.imageReference))
        let preview = try await model.prunePreview(.unusedImages)
        #expect(!preview.candidates.isEmpty)
        #expect(preview.candidates(in: .images).allSatisfy { !used.contains($0.id) })

        await model.prune(preview)
        #expect(model.images.allSatisfy { used.contains($0.reference) })
        #expect(model.pruneSummary != nil)
    }
}
