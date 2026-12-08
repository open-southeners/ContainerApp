import Foundation
import Testing
@testable import ContainerApp

@MainActor
@Suite("Builder management")
struct BuilderTests {

    private func makeModel() async throws -> ContainersViewModel {
        let suiteName = "com.opensoutheners.ContainerAppTests.BuilderTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        let mock = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: mock,
            composeRuntime: MockComposeRuntime(containerRuntime: mock),
            composeStore: ComposeProjectStore(defaults: try #require(UserDefaults(suiteName: suiteName)))
        )
        await model.refresh()
        return model
    }

    @Test("Status is read once the system runs")
    func load() async throws {
        let model = try await makeModel()
        #expect(!model.builderStatusLoaded)
        await model.loadBuilderStatus()
        #expect(model.builderStatusLoaded)
        let builder = try #require(model.builderStatus)
        #expect(builder.state == .running)
        #expect(builder.resourcesText == "2 CPUs, 2 GB")
    }

    @Test("Stop, start and delete")
    func lifecycle() async throws {
        let model = try await makeModel()
        await model.loadBuilderStatus()

        await model.stopBuilder()
        #expect(model.builderStatus?.state == .stopped)
        #expect(model.builderStatus?.address == nil)
        #expect(model.builderAction == nil)

        await model.startBuilder()
        #expect(model.builderStatus?.state == .running)

        await model.deleteBuilder()
        #expect(model.builderStatus == nil)
        #expect(model.builderStatusLoaded)

        // Start creates it again.
        await model.startBuilder()
        #expect(model.builderStatus?.state == .running)
        #expect(model.builderError == nil)
    }

    @Test("Nothing is done to the builder while a build runs")
    func busyDuringBuild() async throws {
        let model = try await makeModel()
        await model.loadBuilderStatus()
        model.imageBuild = ImageBuild(
            id: UUID(),
            request: ImageBuildRequest(contextDirectory: URL(filePath: "/tmp"), dockerfile: URL(filePath: "/tmp/Dockerfile"), tag: "x:1")
        )
        await model.deleteBuilder()
        #expect(model.builderStatus != nil)
    }

    @Test("A stopped system clears the status")
    func systemStopped() async throws {
        let model = try await makeModel()
        await model.loadBuilderStatus()
        model.systemStatus = .stopped
        await model.loadBuilderStatus()
        #expect(model.builderStatus == nil)
        #expect(!model.builderStatusLoaded)
    }
}
