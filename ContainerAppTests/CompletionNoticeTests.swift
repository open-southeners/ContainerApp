import Foundation
import Testing
@testable import ContainerApp

/// Stands in for the Notification Center: posts when `posts` is true, as the real
/// notifier does while the app is in the background and allowed to.
@MainActor
private final class RecordingCompletionNotifier: CompletionNotifying {
    var posts: Bool
    private(set) var prepared = 0
    private(set) var delivered: [CompletionNotice] = []

    init(posts: Bool) { self.posts = posts }

    func prepare() { prepared += 1 }

    func deliver(_ notice: CompletionNotice) async -> Bool {
        guard posts else { return false }
        delivered.append(notice)
        return true
    }
}

@Suite("Finished-task notices")
@MainActor
struct CompletionNoticeTests {

    @Test("Posted only in the background, with the setting on and permission given")
    func shouldPost() {
        #expect(CompletionNotice.shouldPost(isEnabled: true, isAppActive: false, isAuthorized: true))
        #expect(!CompletionNotice.shouldPost(isEnabled: true, isAppActive: true, isAuthorized: true))
        #expect(!CompletionNotice.shouldPost(isEnabled: false, isAppActive: false, isAuthorized: true))
        #expect(!CompletionNotice.shouldPost(isEnabled: true, isAppActive: false, isAuthorized: false))
    }

    @Test("Links open a dashboard page or a container")
    func links() {
        let page = CompletionNotice(identifier: "a", title: "t", body: "b", section: .images)
        #expect(page.link?.absoluteString == "container-app://dashboard/images")
        let container = CompletionNotice(identifier: "a", title: "t", body: "b", containerID: "web")
        #expect(container.link?.absoluteString == "container-app://container/web")
    }

    @Test("A dashboard link switches the sidebar page")
    func openDashboardPage() throws {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        model.open(try #require(URL(string: "container-app://dashboard/volumes")))
        #expect(model.sidebarSelection == .volumes)
        model.open(try #require(URL(string: "container-app://dashboard")))
        #expect(model.sidebarSelection == .volumes)
    }

    @Test("A posted pull result replaces the banner, and clears an older one")
    func postedPull() async {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        let notifier = RecordingCompletionNotifier(posts: true)
        model.completionNotifier = notifier
        model.imageActionResult = "Tagged a as b"

        #expect(await model.pullImage(reference: "caddy:2"))
        #expect(model.imageActionResult == nil)
        #expect(notifier.prepared == 1)
        #expect(notifier.delivered.map(\.body) == ["Pulled caddy:2"])
        #expect(notifier.delivered.first?.link?.absoluteString == "container-app://dashboard/images")
    }

    @Test("When nothing can be posted the banner shows the result")
    func bannerFallback() async {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        let notifier = RecordingCompletionNotifier(posts: false)
        model.completionNotifier = notifier

        #expect(await model.pullImage(reference: "caddy:2"))
        #expect(model.imageActionResult == "Pulled caddy:2")
        #expect(notifier.delivered.isEmpty)
    }

    @Test("A prune result is posted with its page")
    func postedPrune() async throws {
        let model = ContainersViewModel(runtime: MockContainerRuntime())
        await model.refresh()
        let notifier = RecordingCompletionNotifier(posts: true)
        model.completionNotifier = notifier

        let preview = try await model.prunePreview(.stoppedContainers)
        try #require(!preview.candidates(in: .containers).isEmpty)
        await model.prune(preview)
        #expect(model.pruneSummary == nil)
        let notice = try #require(notifier.delivered.first)
        #expect(notice.title == "Prune finished")
        #expect(notice.body.hasPrefix("Deleted "))
        #expect(notice.link?.absoluteString == "container-app://dashboard/stopped")
    }
}
