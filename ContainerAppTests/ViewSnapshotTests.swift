import AppKit
import Foundation
import SnapshotTesting
import SwiftUI
import Testing
@testable import ContainerApp

/// Pixel snapshots of the dashboard pages, their detail panels, the prune sheet and
/// the Settings tabs, on the mock runtime's demo data.
///
/// Rendering differs between macOS versions, so references live in a folder per major
/// version (`__Snapshots__/macOS-27/`). Every test renders its view on any macOS, but
/// compares pixels only where that version has references; elsewhere (CI runs an older
/// macOS) it just checks that the view renders. To record or update the references,
/// run the suite with `TEST_RUNNER_SNAPSHOT_RECORD=1` in the environment:
///
///     TEST_RUNNER_SNAPSHOT_RECORD=1 xcodebuild -scheme ContainerApp \
///       -destination 'platform=macOS,arch=arm64' test -only-testing:ContainerAppTests/ViewSnapshotTests
@MainActor
@Suite("View snapshots", .serialized)
struct ViewSnapshotTests {

    // MARK: Pages

    @Test("Containers page with the selected container's details")
    func containersPage() async throws {
        let model = try await makeModel(section: .all)
        let index = try #require(model.containers.firstIndex { $0.state == .running })
        undate(&model.containers[index])
        model.selectedContainerID = model.containers[index].id
        try await snapshot(ContainerContentView(), model: model, named: "containers")
    }

    @Test("Recreate sheet for a container whose image was pulled again")
    func recreateSheet() async throws {
        let model = try await makeModel(section: .all)
        let web = try #require(model.containers.first { $0.name == "web" })
        let sheet = RecreateContainerSheet(container: web, freshness: model.freshness(of: web), canPull: true)
        try await snapshot(sheet, model: model, size: CGSize(width: 460, height: 260), named: "recreate-sheet")
    }

    @Test("Containers page with nothing selected")
    func containersPageEmptySelection() async throws {
        let model = try await makeModel(section: .stopped)
        try await snapshot(ContainerContentView(), model: model, named: "stopped")
    }

    @Test("Images page with the selected image's details")
    func imagesPage() async throws {
        let model = try await makeModel(section: .images)
        await model.checkImageUpdates()
        let index = try #require(model.images.firstIndex { $0.isInUse })
        model.images[index].createdAt = nil
        model.selectedImageID = model.images[index].id
        try await snapshot(ContainerContentView(), model: model, named: "images")
    }

    @Test("Images page while a pull is running, with the last result")
    func imagesPageTransfer() async throws {
        let model = try await makeModel(section: .images)
        var progress = ImageTransferProgress()
        progress.apply([.description("Fetching image"), .setTotalSize(48_000_000), .setSize(18_000_000)])
        model.imageTransfer = ImageTransfer(id: UUID(), title: "Pulling caddy:2", progress: progress)
        model.imageActionResult = "Tagged nginx:latest as registry.local/web:1.0"
        try await snapshot(ContainerContentView(), model: model, named: "images-transfer")
    }

    @Test("Volumes page with the selected volume's details")
    func volumesPage() async throws {
        let model = try await makeModel(section: .volumes)
        try #require(!model.volumes.isEmpty)
        model.volumes[0].createdAt = nil
        model.selectedVolumeName = model.volumes[0].name
        try await snapshot(ContainerContentView(), model: model, named: "volumes")
    }

    @Test("Networks page with the selected network's details")
    func networksPage() async throws {
        let model = try await makeModel(section: .networks)
        try #require(!model.networks.isEmpty)
        model.networks[0].createdAt = nil
        model.selectedNetworkName = model.networks[0].name
        try await snapshot(ContainerContentView(), model: model, named: "networks")
    }

    @Test("Compose page with the selected project's services")
    func composePage() async throws {
        let model = try await makeModel(section: .compose)
        var project = try ComposeFileParser.parse(
            text: """
            name: shop
            services:
              db:
                image: postgres:17
              web:
                image: nginx:latest
                depends_on: [db]
              debug:
                image: busybox:latest
                profiles: [debug]
            """,
            fileURL: URL(fileURLWithPath: "/Users/demo/Projects/shop/compose.yml")
        )
        project.activeProfiles = []
        model.composeProjects = [project]
        model.selectedComposeProjectID = project.id
        try await snapshot(ContainerContentView(), model: model, named: "compose")
    }

    // MARK: Prune sheet

    @Test("Prune sheet", arguments: [PruneKind.stoppedContainers, .unusedImages, .everything])
    func pruneSheet(kind: PruneKind) async throws {
        let model = try await makeModel(section: .all)
        try await snapshot(PruneSheet(kind: kind), model: model, size: nil, named: "prune-\(kind.id)")
    }

    // MARK: Build sheet

    @Test("Build Image sheet filled in for a dropped Dockerfile")
    func buildSheetForm() async throws {
        let model = try await makeModel(section: .images)
        // A fixed path, so the fields read the same on every machine.
        let folder = URL(filePath: "/tmp/ContainerAppSnapshots/web", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dockerfile = folder.appending(path: "Dockerfile.dev")
        try """
            ARG NODE_VERSION=22
            FROM node:${NODE_VERSION}-alpine AS build
            ARG APP_ENV=production
            RUN npm ci && npm run build
            FROM nginx:alpine AS runtime
            COPY --from=build /app/dist /usr/share/nginx/html
            """.write(to: dockerfile, atomically: true, encoding: .utf8)
        model.openBuildSheet(dockerfile: dockerfile)
        model.buildDraft.buildArgs = [KeyValueEntry(key: "VERSION", value: "1.4"), KeyValueEntry(key: "APP_ENV")]
        model.buildDraft.labels = [KeyValueEntry(key: "org.opencontainers.image.source", value: "https://example.com/web")]
        try await snapshot(BuildImageSheet(), model: model, size: nil, named: "build-form")
    }

    @Test("Build Image sheet showing a finished build's output")
    func buildSheetOutput() async throws {
        let model = try await makeModel(section: .images)
        var build = ImageBuild(
            id: UUID(),
            request: ImageBuildRequest(
                contextDirectory: URL(filePath: "/tmp/web"), dockerfile: URL(filePath: "/tmp/web/Dockerfile"),
                tag: "web:dev"
            )
        )
        build.output.feed(Data("""
            [+] Building 2.4s (6/6) FINISHED
             => [internal] load build definition from Dockerfile                       0.0s
             => => transferring dockerfile: 110B                                       0.0s
             => [internal] load .dockerignore                                          0.0s
             => [linux/arm64 1/2] FROM docker.io/library/alpine:3.23                    0.3s
             => [linux/arm64 2/2] RUN apk add --no-cache curl                          2.0s
             => exporting to oci image format                                          0.1s

            """.utf8))
        build.status = .succeeded(reference: "docker.io/library/web:dev")
        model.imageBuild = build
        try await snapshot(BuildImageSheet(), model: model, size: nil, named: "build-output")
    }

    // MARK: Run sheet

    @Test("Run Container sheet filled in from an image")
    func runSheetForm() async throws {
        let model = try await makeModel(section: .all)
        model.openRunSheet(image: "docker.io/library/caddy:2")
        model.runDraft.command = "caddy file-server --root /srv"
        model.runDraft.ports = [KeyValueEntry(key: "8080", value: "80")]
        model.runDraft.mounts = [KeyValueEntry(key: "site-data", value: "/srv:ro")]
        try await snapshot(RunContainerSheet(), model: model, size: nil, named: "run-form")
    }

    @Test("Run Container sheet while the image is fetched")
    func runSheetProgress() async throws {
        let model = try await makeModel(section: .all)
        model.openRunSheet(image: "docker.io/library/caddy:2")
        var progress = ImageTransferProgress()
        progress.apply([.description("Fetching image"), .setTotalSize(48_000_000), .setSize(18_000_000)])
        let request = try model.runDraft.request().get()
        model.containerLaunch = ContainerLaunch(id: UUID(), request: request, progress: progress)
        try await snapshot(RunContainerSheet(), model: model, size: nil, named: "run-progress")
    }

    // MARK: System page and command palette

    @Test("System page overview")
    func systemPage() async throws {
        let model = try await makeModel(section: .system)
        try await snapshot(ContainerContentView(), model: model, named: "system")
    }

    @Test("Command palette")
    func commandPalette() async throws {
        let model = try await makeModel(section: .all)
        try await snapshot(CommandPaletteView {}, model: model, size: CGSize(width: 680, height: 520), named: "palette")
    }

    @Test("Badge stack, collapsed and fanned out")
    func badgeStack() async throws {
        let model = try await makeModel(section: .all)
        let badges = [
            StatusBadge(title: "Running", systemImage: "play.circle.fill", color: .green),
            StatusBadge(title: "Newer Image", systemImage: "arrow.triangle.2.circlepath", color: .orange),
            .updateAvailable(help: ""),
        ]
        let view = VStack(alignment: .leading, spacing: 24) {
            BadgeStack(badges: badges)
            BadgeStack(badges: badges, startsExpanded: true)
            BadgeStack(badges: [.inUse])
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        try await snapshot(view, model: model, size: CGSize(width: 420, height: 160), named: "badges")
    }

    // MARK: Menu bar

    @Test("Menu bar readouts: everything, count and CPU, memory only, disk only")
    func menuBarReadouts() async throws {
        let model = try await makeModel(section: .all)
        let cpu: [Double] = [5, 12, 30, 22, 48, 35, 60, 41, 20, 26, 18, 9]
        let readouts: [MenuBarReadout] = [.all, [.runningCount, .cpu], [.memory], [.disk], []]
        let view = VStack(alignment: .leading, spacing: 8) {
            ForEach(readouts, id: \.rawValue) { readout in
                Image(nsImage: MenuBarLabel.render(
                    runningCount: 4, cpu: cpu, cpuScale: 100, memoryBytes: 1_536 << 20,
                    diskBytes: 12_400_000_000, readout: readout
                ))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        try await snapshot(view, model: model, size: CGSize(width: 240, height: 180), named: "menu-bar-readouts")
    }

    // MARK: Settings

    @Test("Settings → System")
    func systemSettings() async throws {
        let model = try await makeModel(section: .all)
        let tab = Form { ContainerSystemSettingsSections() }.formStyle(.grouped)
        try await snapshot(tab, model: model, size: CGSize(width: 620, height: 620), named: "settings-system")
    }

    @Test("Settings → Storage")
    func storageSettings() async throws {
        let model = try await makeModel(section: .all)
        try await snapshot(StorageSettingsTab(), model: model, size: CGSize(width: 620, height: 620), named: "settings-storage")
    }

    @Test("Settings → Network")
    func networkSettings() async throws {
        let model = try await makeModel(section: .all)
        await model.loadSystemSettings()
        await model.loadDNSDomains()
        await model.loadRegistryLogins()
        try await snapshot(NetworkSettingsTab(), model: model, size: CGSize(width: 620, height: 900), named: "settings-network")
    }

    // MARK: Harness

    /// Detail panels show dates in full, and the demo data's dates follow the clock,
    /// so the selected item's dates are cleared ("–") to keep its reference stable.
    /// Tables show calendar-relative dates ("5 days ago", "last week"), which the demo
    /// data keeps steady by using ages in whole days under a week, weeks or months.
    private func undate(_ container: inout ContainerSummary) {
        container.createdAt = nil
        container.startedAt = nil
    }

    /// A view model on fresh demo data, refreshed once, showing `section`.
    private func makeModel(section: SidebarSection) async throws -> ContainersViewModel {
        let suiteName = "com.opensoutheners.ContainerAppTests.ViewSnapshotTests"
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        let mock = MockContainerRuntime()
        let model = ContainersViewModel(
            runtime: mock,
            composeRuntime: MockComposeRuntime(containerRuntime: mock),
            composeStore: ComposeProjectStore(defaults: try #require(UserDefaults(suiteName: suiteName)))
        )
        model.sidebarSelection = section
        await model.refresh()
        #expect(model.systemStatus == .running)
        return model
    }

    /// Renders `view` in light mode in an off-screen window, lets its own loading
    /// finish, then compares it with the reference (see the suite's notes).
    /// `size: nil` uses the view's own fitting size, for sheets.
    private func snapshot(
        _ view: some View,
        model: ContainersViewModel,
        size: CGSize? = CGSize(width: 1000, height: 640),
        named name: String,
        fileID: StaticString = #fileID,
        filePath: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line,
        column: UInt = #column
    ) async throws {
        Self.pinScrollerStyle
        // Overlay scroll bars flash in while content loads, so some renders caught one.
        let hosting = NSHostingView(rootView: view.environment(model).scrollIndicators(.never))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size ?? CGSize(width: 600, height: 400)),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        // Programmatic windows default to releasing themselves on close, which ARC then
        // releases again: a crash that can surface in a later test.
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        defer {
            window.contentView = nil
            window.close()
        }

        // Let `.task`s load (inspect, prune preview: the mock waits ~200 ms per call)
        // and the layout settle.
        try await Task.sleep(for: .milliseconds(900))
        if size == nil {
            hosting.frame.size = hosting.fittingSize
            window.setContentSize(hosting.fittingSize)
        }
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.frame.width > 0 && hosting.frame.height > 0)

        let directory = Self.referenceDirectory(filePath: filePath)
        let recording = ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] == "1"
        guard recording || FileManager.default.fileExists(atPath: directory) else { return }

        let failure = verifySnapshot(
            of: hosting as NSView,
            as: .image(precision: 1, perceptualPrecision: 0.98),
            named: name,
            record: recording ? .all : .never,
            snapshotDirectory: directory,
            fileID: fileID,
            file: filePath,
            testName: Self.fileSafe(testName),
            line: line,
            column: column
        )
        if let failure, !recording {
            Issue.record(Comment(rawValue: failure))
        }
    }

    /// Scroll bars follow the Mac's "Show scroll bars" setting, which changes with a
    /// connected mouse: always-visible ones take room from lists and sheets. Pinned to
    /// overlay bars for this process only (the argument domain isn't saved).
    private static let pinScrollerStyle: Void = {
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }()

    /// `ContainerAppTests/__Snapshots__/macOS-<major>`.
    private static func referenceDirectory(filePath: StaticString) -> String {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        return URL(fileURLWithPath: "\(filePath)")
            .deletingLastPathComponent()
            .appendingPathComponent("__Snapshots__/macOS-\(major)")
            .path
    }

    /// `pruneSheet(kind:)` → `pruneSheet`.
    private static func fileSafe(_ name: String) -> String {
        String(name.prefix { $0 != "(" })
    }
}
