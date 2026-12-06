import Foundation
import Testing
@testable import ContainerApp

@Suite("In-app updates")
struct AppUpdaterTests {

    private let configured: [String: Any] = [
        "SUFeedURL": "https://github.com/open-southeners/ContainerApp/releases/latest/download/appcast.xml",
        "SUPublicEDKey": "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ=",
    ]

    @Test("A release build with a feed and a public key updates itself")
    func configuredRelease() {
        #expect(AppUpdater.canUpdate(info: configured, environment: [:], isDebug: false))
    }

    @Test("Debug builds, unit test hosts and builds without a key or an https feed don't")
    func notUpdating() {
        #expect(!AppUpdater.canUpdate(info: configured, environment: [:], isDebug: true))
        #expect(!AppUpdater.canUpdate(info: configured, environment: ["XCTestConfigurationFilePath": "/x"], isDebug: false))

        var noKey = configured
        noKey["SUPublicEDKey"] = "  "
        #expect(!AppUpdater.canUpdate(info: noKey, environment: [:], isDebug: false))

        var plainHTTP = configured
        plainHTTP["SUFeedURL"] = "http://example.com/appcast.xml"
        #expect(!AppUpdater.canUpdate(info: plainHTTP, environment: [:], isDebug: false))
    }

    @Test("The app points Sparkle at the latest release's appcast, and its build number is the version")
    func bundledSettings() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["SUFeedURL"] as? String
                == "https://github.com/open-southeners/ContainerApp/releases/latest/download/appcast.xml")
        #expect(info["CFBundleVersion"] as? String == info["CFBundleShortVersionString"] as? String)
    }

    @Test("While hosting tests the updater stays off")
    @MainActor
    func offInTests() {
        let updater = AppUpdater()
        #expect(!updater.isAvailable)
        #expect(!updater.canCheckForUpdates)
    }
}
