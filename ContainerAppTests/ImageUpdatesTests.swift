import ContainerizationOCI
import ContainerResource
import Foundation
import Testing
@testable import ContainerApp

@Suite("Image update rules")
struct ImageUpdatesTests {

    private func image(_ reference: String, digest: String = "sha256:new", built: Bool = false) -> ImageSummary {
        let tag = reference.split(separator: "/").last.flatMap { $0.split(separator: ":").dropFirst().first }.map(String.init)
        return ImageSummary(
            id: reference, reference: reference, displayName: reference, tag: tag, digestShort: "",
            sizeBytes: nil, architectures: [], digest: digest, isBuiltLocally: built
        )
    }

    private func container(_ reference: String, digest: String?) -> ContainerSummary {
        ContainerSummary(id: "c", name: "c", image: reference, state: .running, imageReference: reference, imageDigest: digest)
    }

    @Test("Only tags from a registry are asked about", arguments: [
        ("docker.io/library/nginx:latest", true),
        ("ghcr.io/owner/app:1.0", true),
        ("localhost:5000/app:dev", true),
        ("docker.io/library/nginx@sha256:abc", false),
        ("docker.io/library/nginx", false),
        ("proalt-portal:dev", false),
    ])
    func checkableReferences(reference: String, expected: Bool) {
        #expect(ImageUpdates.isCheckable(reference: reference) == expected)
    }

    @Test("Built and loaded images aren't asked about")
    func builtImages() {
        #expect(ImageUpdates.isCheckable(image("docker.io/library/app:latest")))
        #expect(!ImageUpdates.isCheckable(image("docker.io/library/app:latest", built: true)))
    }

    @Test("An answer only applies to the image it was made against")
    func staleAnswers() {
        let check = ImageUpdateCheck(localDigest: "sha256:old", outcome: .updateAvailable, checkedAt: .now)
        let checks = ["docker.io/library/nginx:latest": check]
        #expect(ImageUpdates.outcome(for: image("docker.io/library/nginx:latest", digest: "sha256:old"), in: checks) == .updateAvailable)
        #expect(ImageUpdates.outcome(for: image("docker.io/library/nginx:latest", digest: "sha256:new"), in: checks) == nil)
    }

    @Test("Containers compare their image digest with the image and its registry")
    func freshness() {
        let reference = "docker.io/library/nginx:latest"
        let images = [image(reference, digest: "sha256:new")]
        let update = [reference: ImageUpdateCheck(localDigest: "sha256:new", outcome: .updateAvailable, checkedAt: .now)]

        #expect(ImageUpdates.freshness(of: container(reference, digest: "sha256:new"), images: images, checks: [:]) == .current)
        #expect(ImageUpdates.freshness(of: container(reference, digest: "sha256:old"), images: images, checks: [:]) == .newerImagePulled)
        #expect(ImageUpdates.freshness(of: container(reference, digest: "sha256:new"), images: images, checks: update) == .updateAvailable)
        // A newer local image beats the registry: recreating uses it without a pull.
        #expect(ImageUpdates.freshness(of: container(reference, digest: "sha256:old"), images: images, checks: update) == .newerImagePulled)
        #expect(ImageUpdates.freshness(of: container(reference, digest: nil), images: images, checks: update) == .current)
        #expect(ImageUpdates.freshness(of: container("docker.io/library/gone:1", digest: "sha256:x"), images: images, checks: update) == .current)
    }

    @Test("Background checks wait the interval")
    func checkDue() {
        let now = Date()
        #expect(ImageUpdates.isCheckDue(lastCheck: nil, now: now))
        #expect(!ImageUpdates.isCheckDue(lastCheck: now.addingTimeInterval(-60), now: now))
        #expect(ImageUpdates.isCheckDue(lastCheck: now.addingTimeInterval(-ImageUpdates.checkInterval), now: now))
    }

    @Test("A single-manifest tag compares by the manifest inside the store's wrapper index")
    func comparableDigest() {
        let manifest = Descriptor(mediaType: MediaTypes.imageManifest, digest: "sha256:manifest", size: 1)
        let wrapped = Index(manifests: [manifest], annotations: [AnnotationKeys.containerizationIndexIndirect: "true"])
        #expect(ContainerAPIRuntime.comparableDigest(ownDigest: "sha256:wrapper", index: wrapped) == "sha256:manifest")
        let plain = Index(manifests: [manifest])
        #expect(ContainerAPIRuntime.comparableDigest(ownDigest: "sha256:index", index: plain) == "sha256:index")
    }

    @Test("Images and containers carry their digests from the library")
    func mapping() throws {
        let images = try decodeFixture([ImageResource].self, named: "image-list").map { $0.toImageSummary() }
        let alpine = try #require(images.first { $0.reference == "docker.io/library/alpine:latest" })
        #expect(alpine.digest == "sha256:a2d49ea686c2adfe3c992e47dc3b5e7fa6e6b5055609400dc2acaeb241c829f4")
        #expect(!alpine.isBuiltLocally)

        let containers = try decodeFixture([ManagedContainer].self, named: "list-all").map { $0.toContainerSummary() }
        #expect(containers.first?.imageDigest == alpine.digest)
    }
}

@MainActor
@Suite("Image updates in the view model")
struct ImageUpdatesViewModelTests {

    private func makeModel() async -> ContainersViewModel {
        let model = ContainersViewModel(
            runtime: MockContainerRuntime(),
            composeRuntime: MockComposeRuntime(),
            composeStore: ComposeProjectStore(defaults: UserDefaults(suiteName: "ImageUpdatesTests-\(UUID())")!)
        )
        await model.refresh()
        return model
    }

    private func container(_ name: String, in model: ContainersViewModel) throws -> ContainerSummary {
        try #require(model.containers.first { $0.name == name })
    }

    @Test("Checking marks images with a newer registry image and the containers using them")
    func check() async throws {
        let model = await makeModel()
        #expect(try model.freshness(of: container("postgres", in: model)) == .current)
        #expect(try model.freshness(of: container("web", in: model)) == .newerImagePulled)

        await model.checkImageUpdates()
        #expect(model.imagesWithUpdates.map(\.reference) == ["docker.io/library/postgres:17"])
        #expect(try model.freshness(of: container("postgres", in: model)) == .updateAvailable)
        #expect(try model.freshness(of: container("redis", in: model)) == .current)
        #expect(model.lastImageUpdateCheck != nil)
    }

    @Test("Recreating after pulling leaves the container on the newest image")
    func recreateWithPull() async throws {
        let model = await makeModel()
        await model.checkImageUpdates()
        let failure = await model.recreate(try container("postgres", in: model), pullFirst: true)
        #expect(failure == nil)
        #expect(try model.freshness(of: container("postgres", in: model)) == .current)
        #expect(model.imagesWithUpdates.isEmpty)
        #expect(model.containerRecreation == nil)
    }

    @Test("Recreating switches a container to the image already pulled")
    func recreateFromLocalImage() async throws {
        let model = await makeModel()
        #expect(await model.recreate(try container("web", in: model), pullFirst: false) == nil)
        #expect(try model.freshness(of: container("web", in: model)) == .current)
    }

    @Test("Pulling an update clears the image's badge")
    func pullUpdate() async throws {
        let model = await makeModel()
        await model.checkImageUpdates()
        let postgres = try #require(model.imagesWithUpdates.first)
        #expect(await model.pullUpdate(for: postgres))
        #expect(model.imagesWithUpdates.isEmpty)
        // The container still runs the old image until it's recreated.
        #expect(try model.freshness(of: container("postgres", in: model)) == .newerImagePulled)
    }
}
