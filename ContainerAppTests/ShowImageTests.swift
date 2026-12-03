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
