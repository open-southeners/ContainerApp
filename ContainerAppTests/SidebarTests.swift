import Testing
@testable import ContainerApp

@Suite("Sidebar")
struct SidebarTests {

    @Test("Every page sits in exactly one group")
    func groupsCoverEveryPage() {
        let grouped = SidebarGroup.allCases.flatMap(\.sections)
        #expect(grouped.count == SidebarSection.allCases.count)
        #expect(Set(grouped) == Set(SidebarSection.allCases))
    }

    @Test("Badges count what each page lists", .timeLimit(.minutes(1)))
    @MainActor
    func counts() async {
        let vm = ContainersViewModel(runtime: MockContainerRuntime())
        await vm.refresh()
        #expect(vm.count(of: .all) == vm.containers.count)
        #expect(vm.count(of: .running) + vm.count(of: .stopped) == vm.count(of: .all))
        #expect(vm.count(of: .stopped) == 2)
        #expect(vm.count(of: .images) == vm.images.count)
        #expect(vm.count(of: .volumes) == 5)
        #expect(vm.count(of: .networks) == 4)
    }
}
