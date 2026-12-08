import Foundation
import Testing
@testable import ContainerApp

// Everything here runs on mocks and pure functions: nothing is downloaded, installed,
// stopped or started, and the developer's own installation is never touched.

// MARK: - Fixtures

private let brew = URL(filePath: "/opt/homebrew/bin/brew")

private func tool(_ path: String, _ version: String?, _ source: ToolSource) -> InstalledTool {
    InstalledTool(url: URL(filePath: path), version: version, source: source)
}

private let recommendedContainer = ToolchainRequirements.container.recommended.description
private let recommendedCompose = ToolchainRequirements.compose.recommended.description

private func status(
    container: InstalledTool? = nil,
    compose: InstalledTool? = nil,
    homebrew: Bool = false,
    running: Bool = false,
    kernel: Bool = false,
    runningContainers: [String] = []
) -> ToolchainStatus {
    ToolchainStatus(
        container: container,
        compose: compose,
        homebrew: homebrew ? brew : nil,
        systemRunning: running,
        hasKernel: kernel,
        runningContainers: runningContainers
    )
}

// MARK: - Versions

@Suite("Tool versions")
struct ToolVersionTests {
    @Test("Parses and compares part by part, ignoring suffixes")
    func compare() throws {
        #expect(ToolVersion("1.7.1")! > ToolVersion("1.7.0")!)
        #expect(ToolVersion("1.10.0")! > ToolVersion("1.9.9")!)
        #expect(ToolVersion("1.7")! == ToolVersion("1.7.0")!)
        #expect(ToolVersion("1.7.1_3")! == ToolVersion("1.7.1")!)
        #expect(ToolVersion("v1.3.0-beta.1")! == ToolVersion("1.3.0")!)
        #expect(ToolVersion("abc") == nil)
        #expect(ToolVersion("") == nil)
    }

    @Test("A requirement grades installed versions")
    func states() {
        let requirement = ToolchainRequirements.container
        #expect(requirement.state(of: "0.9.0") == .belowMinimum)
        #expect(requirement.state(of: requirement.minimum.description) == .outdated || requirement.minimum == requirement.recommended)
        #expect(requirement.state(of: recommendedContainer) == .current)
        #expect(requirement.state(of: "99.0.0") == .current)
        #expect(requirement.state(of: nil) == .unknownVersion)
    }

    @Test("The recommended container is the apple/container version the app is built against")
    func recommendedMatchesPin() throws {
        // Unit tests run inside the app, so the main bundle is the app.
        let linked = try #require(LinkedPackageVersions.load(bundle: .main).containerClient)
        #expect(ToolVersion(linked) == ToolchainRequirements.container.recommended)
        #expect(ToolchainRequirements.container.download.url.absoluteString.contains("/\(recommendedContainer)/"))
        #expect(ToolchainRequirements.compose.download.url.absoluteString.contains("/\(recommendedCompose)/"))
        #expect(ToolchainRequirements.container.minimum <= ToolchainRequirements.container.recommended)
        #expect(ToolchainRequirements.compose.minimum <= ToolchainRequirements.compose.recommended)
    }
}

// MARK: - Which copy

@Suite("Choosing among installed copies")
struct InstalledCopyChooserTests {
    let applePackage = InstalledCopyChooser.Candidate(url: URL(filePath: "/usr/local/bin/container"), version: "1.0.0")
    let homebrew = InstalledCopyChooser.Candidate(url: URL(filePath: "/opt/homebrew/bin/container"), version: "1.7.1")

    @Test("The CLI next to the running apiserver wins, even when it's listed second")
    func runningWins() {
        let chosen = InstalledCopyChooser.chooseContainer(
            candidates: [applePackage, homebrew],
            runningInstallRoot: URL(filePath: "/opt/homebrew/"),
            isExecutable: { _ in false }
        )
        #expect(chosen?.path == "/opt/homebrew/bin/container")
    }

    @Test("With the system stopped, the newest copy wins over an old Apple package")
    func newestWhenStopped() {
        let chosen = InstalledCopyChooser.chooseContainer(
            candidates: [applePackage, homebrew], runningInstallRoot: nil, isExecutable: { _ in true }
        )
        #expect(chosen == homebrew.url)
    }

    @Test("A running Apple package keeps the app on it")
    func runningApplePackage() {
        let chosen = InstalledCopyChooser.chooseContainer(
            candidates: [homebrew, applePackage],
            runningInstallRoot: URL(filePath: "/usr/local/"),
            isExecutable: { _ in false }
        )
        #expect(chosen?.path == "/usr/local/bin/container")
    }

    @Test("Unreadable versions lose; ties keep the first; nothing found is nil")
    func edgeCases() {
        let silent = InstalledCopyChooser.Candidate(url: URL(filePath: "/a/container"), version: nil)
        let other = InstalledCopyChooser.Candidate(url: URL(filePath: "/b/container"), version: "1.0.0")
        let same = InstalledCopyChooser.Candidate(url: URL(filePath: "/c/container"), version: "1.0.0")
        #expect(InstalledCopyChooser.newest([silent, other]) == other.url)
        #expect(InstalledCopyChooser.newest([other, same]) == other.url)
        #expect(InstalledCopyChooser.newest([]) == nil)
    }
}

// MARK: - Install support

@Suite("Toolchain install support")
struct ToolchainInstallSupportTests {
    @Test("Copies are told apart by where they live")
    func sources() {
        func source(_ path: String, resolved: String? = nil, compose: Bool = false, package: Bool = true) -> ToolSource {
            ToolchainInstallSupport.source(path: path, resolvedPath: resolved ?? path, isCompose: compose, applePackageInstalled: package)
        }
        #expect(source("/opt/homebrew/bin/container", resolved: "/opt/homebrew/Cellar/container/1.7.1_3/bin/container") == .homebrew)
        #expect(source("/usr/local/bin/container") == .applePackage)
        #expect(source("/usr/local/bin/container", package: false) == .other)
        #expect(source("/usr/local/bin/container-compose", compose: true) == .releaseBinary)
        #expect(source("/usr/local/bin/container-compose", resolved: "/Users/me/bin/container-compose", compose: true) == .other)
        #expect(source("/Users/me/bin/container") == .other)
    }

    static let appleSignature = """
    Package "container.pkg":
       Status: signed by a developer certificate issued by Apple for distribution
       Notarization: trusted by the Apple notary service
       Signed with a trusted timestamp on: 2026-11-07 00:10:04 +0000
       Certificate Chain:
        1. Developer ID Installer: Apple Inc. - Containerization (UPBK2H6LZM)
           Expires: 2030-06-04 16:44:29 +0000
        2. Developer ID Certification Authority
        3. Apple Root CA
    """

    @Test("Apple's notarized package is trusted; another team, or no notarization, isn't")
    func signature() {
        let team = ToolchainRequirements.appleInstallerTeamID
        #expect(ToolchainInstallSupport.isTrustedApplePackage(signatureOutput: Self.appleSignature, teamID: team))
        let otherTeam = Self.appleSignature.replacingOccurrences(of: "Apple Inc. - Containerization (UPBK2H6LZM)", with: "Someone Else (ABCDE12345)")
        #expect(!ToolchainInstallSupport.isTrustedApplePackage(signatureOutput: otherTeam, teamID: team))
        let notNotarized = Self.appleSignature.replacingOccurrences(of: "   Notarization: trusted by the Apple notary service\n", with: "")
        #expect(!ToolchainInstallSupport.isTrustedApplePackage(signatureOutput: notNotarized, teamID: team))
        #expect(!ToolchainInstallSupport.isTrustedApplePackage(signatureOutput: "Package \"x.pkg\":\n   Status: no signature", teamID: team))
    }

    @Test("The administrator script re-checks each file as root before installing it")
    func administratorScript() {
        let script = ToolchainInstallSupport.administratorScript(
            AdministratorActions(installContainerPackage: true, installComposeBinary: true),
            containerPackage: URL(filePath: "/Users/o'brien/Library/Caches/x/container.pkg"),
            composeBinary: URL(filePath: "/tmp/container-compose")
        )
        let lines = script.split(separator: "\n").map(String.init)
        #expect(lines.first == "set -eu")
        // Quoted, with the apostrophe escaped.
        #expect(script.contains(#"'/Users/o'\''brien/Library/Caches/x/container.pkg'"#))
        let packageCheck = lines.firstIndex { $0.contains(ToolchainRequirements.container.download.sha256) }
        let install = lines.firstIndex { $0.hasPrefix("/usr/sbin/installer") }
        #expect(packageCheck != nil && install != nil && packageCheck! < install!)
        let composeCheck = lines.firstIndex { $0.contains(ToolchainRequirements.compose.download.sha256) }
        let composeInstall = lines.firstIndex { $0.contains("/usr/local/bin/container-compose") && $0.hasPrefix("/usr/bin/install") }
        #expect(composeCheck != nil && composeInstall != nil && composeCheck! < composeInstall!)
    }

    @Test("SHA-256 of a file")
    func sha256() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try ToolchainInstallSupport.sha256(of: file)
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

// MARK: - Planning

@Suite("Toolchain plans")
struct ToolchainPlannerTests {
    let containerFile = ToolchainRequirements.container.download
    let composeFile = ToolchainRequirements.compose.download

    @Test("A Mac without Homebrew gets Apple's package and the compose binary, one password, then a first start")
    func freshWithoutHomebrew() {
        let plan = ToolchainPlanner.plan(for: status())
        #expect(plan.steps == [
            .download(containerFile),
            .download(composeFile),
            .administratorInstall(AdministratorActions(installContainerPackage: true, installComposeBinary: true)),
            .startSystem(installKernel: true),
        ])
        #expect(!plan.stopsSystem)
        #expect(plan.downloadBytes == containerFile.sizeBytes + composeFile.sizeBytes)
    }

    @Test("With Homebrew, both come from Homebrew, like the cask")
    func freshWithHomebrew() {
        let plan = ToolchainPlanner.plan(for: status(homebrew: true))
        #expect(plan.steps == [.brewInstall(["container", "container-compose"]), .startSystem(installKernel: true)])
        #expect(!plan.needsAdministrator)
    }

    @Test("Only compose missing: install it, leave the running system alone")
    func composeMissing() {
        let plan = ToolchainPlanner.plan(for: status(
            container: tool("/usr/local/bin/container", recommendedContainer, .applePackage), running: true, kernel: true
        ))
        #expect(plan.steps == [.download(composeFile), .administratorInstall(AdministratorActions(installComposeBinary: true))])
    }

    @Test("Everything current: nothing to do")
    func upToDate() {
        #expect(ToolchainPlanner.plan(for: .demo).isEmpty)
    }

    @Test("An outdated Homebrew runtime is stopped, upgraded and started again")
    func homebrewUpdate() {
        let plan = ToolchainPlanner.plan(for: status(
            container: tool("/opt/homebrew/bin/container", "1.5.0", .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", recommendedCompose, .homebrew),
            homebrew: true, running: true, kernel: true
        ))
        #expect(plan.steps == [.stopSystem, .brewUpgrade(["container"]), .startSystem(installKernel: false)])
        #expect(plan.stopsSystem)
    }

    @Test("An outdated Apple package is downloaded before anything stops")
    func packageUpdate() {
        let plan = ToolchainPlanner.plan(for: status(
            container: tool("/usr/local/bin/container", "1.5.0", .applePackage),
            compose: tool("/usr/local/bin/container-compose", recommendedCompose, .releaseBinary),
            running: true, kernel: true
        ))
        #expect(plan.steps == [
            .download(containerFile),
            .stopSystem,
            .administratorInstall(AdministratorActions(installContainerPackage: true)),
            .startSystem(installKernel: false),
        ])
    }

    @Test("Updates are left out when declined, but a too-old tool is still installed")
    func declinedUpdates() {
        let outdated = status(
            container: tool("/opt/homebrew/bin/container", "1.5.0", .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", "1.2.0", .homebrew),
            homebrew: true, running: true, kernel: true
        )
        #expect(ToolchainPlanner.plan(for: outdated, includeUpdates: false).steps == [.brewUpgrade(["container-compose"])])
    }

    @Test("A custom install is never replaced, only explained")
    func customInstall() {
        let plan = ToolchainPlanner.plan(for: status(
            container: tool("/Users/me/bin/container", "1.5.0", .other),
            compose: tool("/Users/me/bin/container-compose", "1.2.0", .other),
            running: true, kernel: true
        ))
        #expect(plan.steps.isEmpty)
        #expect(plan.manualNotes.count == 2)
    }

    @Test("A system that never started gets its kernel and a start; one the user stopped stays stopped")
    func starting() {
        let installed = status(
            container: tool("/opt/homebrew/bin/container", recommendedContainer, .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", recommendedCompose, .homebrew),
            homebrew: true
        )
        #expect(ToolchainPlanner.plan(for: installed).steps == [.startSystem(installKernel: true)])
        var stopped = installed
        stopped.hasKernel = true
        #expect(ToolchainPlanner.plan(for: stopped).isEmpty)
    }
}

// MARK: - When to open

@Suite("Setup window at launch")
struct ToolchainSetupTriggerTests {
    @Test("Missing container opens it at every launch")
    func missing() {
        #expect(ToolchainSetupTrigger.shouldOpenAtLaunch(status: status(), appVersion: "1.8.0", lastCheckedAppVersion: "1.8.0"))
    }

    @Test("Updates are offered once per app version")
    func updatesOncePerVersion() {
        let outdated = status(
            container: tool("/opt/homebrew/bin/container", "1.5.0", .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", recommendedCompose, .homebrew),
            homebrew: true, running: true, kernel: true
        )
        #expect(ToolchainSetupTrigger.shouldOpenAtLaunch(status: outdated, appVersion: "1.8.0", lastCheckedAppVersion: "1.7.0"))
        #expect(ToolchainSetupTrigger.shouldOpenAtLaunch(status: outdated, appVersion: "1.8.0", lastCheckedAppVersion: nil))
        #expect(!ToolchainSetupTrigger.shouldOpenAtLaunch(status: outdated, appVersion: "1.8.0", lastCheckedAppVersion: "1.8.0"))
    }

    @Test("Nothing to do: never opens")
    func upToDate() {
        #expect(!ToolchainSetupTrigger.shouldOpenAtLaunch(status: .demo, appVersion: "1.8.0", lastCheckedAppVersion: nil))
    }
}

// MARK: - Setup model

@MainActor
@Suite("Setup model")
struct ToolchainSetupModelTests {
    private func defaults() -> UserDefaults {
        let name = "ToolchainSetupModelTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("A fresh Mac without Homebrew: downloads, one admin step, then starts the new CLI with a kernel")
    func freshInstall() async {
        let installed = status(
            container: tool("/usr/local/bin/container", recommendedContainer, .applePackage),
            compose: tool("/usr/local/bin/container-compose", recommendedCompose, .releaseBinary),
            running: true, kernel: true
        )
        let installer = MockToolchainInstaller(statuses: [status(), installed])
        let model = ToolchainSetupModel(installer: installer, defaults: defaults(), appVersion: "1.8.0")
        var changed = 0
        model.onSystemChanged = { changed += 1 }

        await model.check()
        #expect(model.phase == .ready)
        #expect(model.canRun)
        await model.run()

        #expect(model.phase == .finished)
        #expect(model.runSteps.allSatisfy { $0.state == .done })
        #expect(model.plan.isEmpty)
        #expect(changed == 1)
        #expect(await installer.calls == [
            "detect",
            "download container-1.7.1-installer-signed.pkg",
            "download container-compose",
            "admin package=container-1.7.1-installer-signed.pkg compose=container-compose",
            "detect",
            "start /usr/local/bin/container kernel",
            "remove downloads",
            "detect",
        ])
    }

    @Test("Stopping the system needs the user's OK, and is announced first")
    func stopNeedsConfirmation() async {
        let outdated = status(
            container: tool("/opt/homebrew/bin/container", "1.5.0", .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", recommendedCompose, .homebrew),
            homebrew: true, running: true, kernel: true, runningContainers: ["web", "db"]
        )
        let installer = MockToolchainInstaller(status: outdated)
        let model = ToolchainSetupModel(installer: installer, defaults: defaults(), appVersion: "1.8.0")
        var announced = false
        model.onWillStopSystem = { announced = true }

        await model.check()
        #expect(model.plan.stopsSystem)
        #expect(!model.canRun)
        await model.run()
        #expect(await installer.calls == ["detect"])

        model.stopConfirmed = true
        await model.run()
        #expect(announced)
        #expect(await installer.calls.contains("stop /opt/homebrew/bin/container"))
        #expect(await installer.calls.contains("brew upgrade container"))
    }

    @Test("A cancelled password prompt stops the run and says nothing was installed")
    func cancelledPassword() async {
        let installer = MockToolchainInstaller(status: status())
        await installer.fail("admin", with: CancellationError())
        let model = ToolchainSetupModel(installer: installer, defaults: defaults(), appVersion: "1.8.0")

        await model.check()
        await model.run()

        guard case .failed(let message) = model.phase else {
            Issue.record("expected a failure, got \(model.phase)")
            return
        }
        #expect(message.contains("cancelled"))
        #expect(model.runSteps.map(\.state) == [.done, .done, .failed, .pending])
        #expect(await !installer.calls.contains { $0.hasPrefix("start") })
        // Downloads are cleaned up even when the install didn't happen.
        #expect(await installer.calls.contains("remove downloads"))
    }

    @Test("A bad download stops before anything is installed")
    func badDownload() async {
        let installer = MockToolchainInstaller(status: status())
        await installer.fail("download container-compose", with: ToolchainError.checksumMismatch(file: "container-compose"))
        let model = ToolchainSetupModel(installer: installer, defaults: defaults(), appVersion: "1.8.0")

        await model.check()
        await model.run()

        #expect(model.phase == .failed(ToolchainError.checksumMismatch(file: "container-compose").localizedDescription))
        #expect(await !installer.calls.contains { $0.hasPrefix("admin") })
    }

    @Test("Launch check asks for the window once per app version when only updates are pending")
    func launchCheck() async {
        let outdated = status(
            container: tool("/opt/homebrew/bin/container", "1.5.0", .homebrew),
            compose: tool("/opt/homebrew/bin/container-compose", recommendedCompose, .homebrew),
            homebrew: true, running: true, kernel: true
        )
        let store = defaults()
        let first = ToolchainSetupModel(installer: MockToolchainInstaller(status: outdated), defaults: store, appVersion: "1.8.0")
        await first.checkAtLaunch()
        #expect(first.openRequested)
        #expect(store.string(forKey: ToolchainSetupModel.lastCheckedVersionKey) == "1.8.0")

        let again = ToolchainSetupModel(installer: MockToolchainInstaller(status: outdated), defaults: store, appVersion: "1.8.0")
        await again.checkAtLaunch()
        #expect(!again.openRequested)
    }
}
