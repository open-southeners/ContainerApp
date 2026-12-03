import Testing
@testable import ContainerApp

@Suite("Showing a container's image")
struct ShowImageTests {

    @Test("A container's image reference finds the image and shows it in Images")
    @MainActor
    func showImage() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        await vm.refresh()
        let image = try #require(vm.images.first)

        #expect(vm.image(withReference: image.reference) == image)
        #expect(vm.image(withReference: "docker.io/library/missing:latest") == nil)

        vm.showImage(image)
        #expect(vm.sidebarSelection == .images)
        #expect(vm.selectedImageID == image.id)
        #expect(vm.imageToReveal == image.id)
    }
}

@Suite("Searching the lists")
struct SearchTests {

    @Test("Search matches any field, ignoring case, accents and outer spaces")
    func matching() {
        #expect(ContainersViewModel.matchesSearch("", "web"))
        #expect(ContainersViewModel.matchesSearch("  ", nil))
        #expect(ContainersViewModel.matchesSearch("WEB", "proalt-web"))
        #expect(ContainersViewModel.matchesSearch(" postgres ", "db", "postgres:17-alpine"))
        #expect(ContainersViewModel.matchesSearch("cafe", "café-api"))
        #expect(!ContainersViewModel.matchesSearch("redis", "web", nil))
    }

    @Test("Each list filters by its own search text")
    @MainActor
    func filtering() async throws {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        await vm.refresh()
        let container = try #require(vm.containers.first)
        let image = try #require(vm.images.first)

        vm.containerSearchText = container.name
        #expect(vm.filteredContainers.contains { $0.id == container.id })
        #expect(vm.filteredContainers.allSatisfy {
            ContainersViewModel.matchesSearch(container.name, $0.name, $0.image)
        })
        // The container search doesn't touch images.
        #expect(vm.sortedImages.count == vm.images.count)

        vm.containerSearchText = "no-such-container-anywhere"
        #expect(vm.filteredContainers.isEmpty)

        vm.imageSearchText = image.displayName
        #expect(vm.sortedImages.contains { $0.id == image.id })
        vm.imageSearchText = "no-such-image-anywhere"
        #expect(vm.sortedImages.isEmpty)
    }
}
