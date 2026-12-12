import Testing
@testable import ContainerApp

@Suite("Menu bar selection")
@MainActor
struct MenuSelectionTests {
    private func makeModel() async -> ContainersViewModel {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        await model.refresh()
        return model
    }

    @Test("Menus act only on the selection of the page being shown", .timeLimit(.minutes(1)))
    func selectionFollowsThePage() async throws {
        let model = await makeModel()
        let container = try #require(model.containers.first)
        let image = try #require(model.images.first)
        model.sidebarSelection = .all
        model.selectedContainerID = container.id
        model.sidebarSelection = .images
        model.selectedImageID = image.id

        #expect(model.menuContainer == nil, "The container chosen on another page doesn't take commands")
        #expect(model.menuImage?.id == image.id)
        #expect(model.menuDeleteTitle == "Delete Image…")

        model.sidebarSelection = .all
        model.selectedContainerID = container.id
        #expect(model.menuImage == nil)
        #expect(model.menuContainer?.id == container.id)
        #expect(model.menuDeleteTitle == "Delete Container")
    }

    @Test("Edit ▸ Delete asks to confirm images, volumes and networks, and skips ones in use", .timeLimit(.minutes(1)))
    func deleteAsksFirst() async throws {
        let model = await makeModel()
        model.sidebarSelection = .images
        let image = try #require(model.images.first)
        model.selectedImageID = image.id
        model.deleteMenuSelection()
        #expect(model.imageToDelete?.id == image.id)
        #expect(model.images.contains { $0.id == image.id }, "Nothing is deleted before the confirmation")

        model.sidebarSelection = .volumes
        let used = try #require(model.volumes.first { !$0.usedBy.isEmpty })
        model.selectedVolumeName = used.name
        #expect(model.menuDeleteTitle == nil, "A volume in use can't be deleted")
        let unused = try #require(model.volumes.first { $0.usedBy.isEmpty })
        model.selectedVolumeName = unused.name
        #expect(model.menuDeleteTitle == "Delete Volume…")
        model.deleteMenuSelection()
        #expect(model.volumeToDelete?.name == unused.name)

        model.sidebarSelection = .networks
        let builtin = try #require(model.networks.first { $0.isBuiltin })
        model.selectedNetworkName = builtin.name
        #expect(model.menuDeleteTitle == nil)
    }

    @Test("Container tabs switch to the containers page", .timeLimit(.minutes(1)))
    func containerTabs() async {
        let model = await makeModel()
        model.sidebarSelection = .images
        model.showContainerTab(.logs)
        #expect(model.sidebarSelection == .all)
        #expect(model.detailTab == .logs)

        model.sidebarSelection = .stopped
        model.showContainerTab(.stats)
        #expect(model.sidebarSelection == .stopped)
        #expect(model.detailTab == .stats)
    }
}
