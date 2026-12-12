import Foundation

/// What the menu bar's Container, Image, Compose and Edit ▸ Delete items act on: the
/// selection of the page being shown, so a container selected earlier doesn't take a
/// command given on the Images page.
extension ContainersViewModel {
    var isShowingContainers: Bool { [.all, .running, .stopped].contains(sidebarSelection) }

    var menuContainer: ContainerSummary? { isShowingContainers ? selectedContainer : nil }
    var menuImage: ImageSummary? { sidebarSelection == .images ? selectedImage : nil }
    var menuVolume: VolumeSummary? { sidebarSelection == .volumes ? selectedVolume : nil }
    var menuNetwork: NetworkSummary? { sidebarSelection == .networks ? selectedNetwork : nil }
    var menuProject: ComposeProject? { sidebarSelection == .compose ? selectedComposeProject : nil }

    /// Edit ▸ Delete's title for the current selection; nil when nothing can be deleted.
    var menuDeleteTitle: String? {
        if menuContainer != nil { return "Delete Container" }
        if menuImage != nil { return "Delete Image…" }
        if let volume = menuVolume { return volume.usedBy.isEmpty ? "Delete Volume…" : nil }
        if let network = menuNetwork { return network.isBuiltin || !network.members.isEmpty ? nil : "Delete Network…" }
        if menuProject != nil { return "Remove Project from List…" }
        return nil
    }

    /// Deletes the selected container at once (as its panel's Delete does), or asks to
    /// confirm deleting the selected image, volume or network, or removing the project.
    func deleteMenuSelection() {
        guard menuDeleteTitle != nil else { return }
        if let container = menuContainer {
            Task { await delete(container) }
        } else if let image = menuImage {
            imageToDelete = image
        } else if let volume = menuVolume {
            volumeToDelete = volume
        } else if let network = menuNetwork {
            networkToDelete = network
        } else if let project = menuProject {
            projectToRemove = project
        }
    }

    /// Shows the selected container's panel on `tab`, switching to All Containers when
    /// another page is showing.
    func showContainerTab(_ tab: ContainerDetailTab) {
        if !isShowingContainers { sidebarSelection = .all }
        detailTab = tab
    }
}
