import Foundation

/// What this release of the app needs from the tools it drives, and where to get
/// them when they're missing. **The one place to change per release**: bump
/// `container.recommended` with the `apple/container` pin in `project.yml` (a test
/// checks they match), and update each download's URL and SHA-256 from the GitHub
/// release (`gh api repos/<owner>/<repo>/releases/tags/<tag>` lists every asset's
/// `digest`).
enum ToolchainRequirements {

    /// Apple's `container` (CLI and apiserver).
    ///
    /// The app's XPC client must stay close to the installed apiserver: within 1.x
    /// Apple has only added optional fields and routes, and the 1.5.0 client was
    /// verified against a 1.0.0 apiserver, so 1.0.0 is the floor; the recommended
    /// version is the one the app is built against.
    static let container = ToolRequirement(
        name: "container",
        minimum: ToolVersion("1.0.0")!,
        recommended: ToolVersion("1.7.1")!,
        homebrewFormula: "container",
        download: ToolDownload(
            url: URL(string: "https://github.com/apple/container/releases/download/1.7.1/container-1.7.1-installer-signed.pkg")!,
            sha256: "b6739caf3d47ca53a78f1a7edf32521420a75c7941838c3cefa75f30b80f5a97",
            sizeBytes: 169_630_704,
            kind: .applePackage
        )
    )

    /// `container-compose` (github.com/Mcrich23/container-compose). 1.3.0 is the
    /// floor because the app passes `--profile` and runs `pull`.
    ///
    /// Its release binary is ad-hoc signed and not notarized, so the pinned SHA-256
    /// is the only proof it's the published file; Homebrew builds it from source.
    static let compose = ToolRequirement(
        name: "container-compose",
        minimum: ToolVersion("1.3.0")!,
        recommended: ToolVersion("1.3.0")!,
        homebrewFormula: "container-compose",
        download: ToolDownload(
            url: URL(string: "https://github.com/Mcrich23/container-compose/releases/download/1.3.0/container-compose")!,
            sha256: "9c0ad99e713ddb96a41252c0a6bbf2c37aa1ef7ecee30a5d48299fdaa49a37e0",
            sizeBytes: 64_376_976,
            kind: .binary
        )
    )

    /// The team that signs Apple's `container` installer package
    /// ("Developer ID Installer: Apple Inc. - Containerization (UPBK2H6LZM)").
    static let appleInstallerTeamID = "UPBK2H6LZM"

    /// The receipt Apple's package leaves (`pkgutil --pkgs`).
    static let applePackageID = "com.apple.container-installer"

    /// Where the app installs `container-compose` when Homebrew isn't there.
    static let composeInstallPath = "/usr/local/bin/container-compose"
}

struct ToolRequirement: Sendable, Equatable {
    let name: String
    let minimum: ToolVersion
    let recommended: ToolVersion
    let homebrewFormula: String
    let download: ToolDownload

    /// How an installed version compares with what the app needs.
    func state(of version: String?) -> ToolState {
        guard let version, let parsed = ToolVersion(version) else { return .unknownVersion }
        if parsed < minimum { return .belowMinimum }
        if parsed < recommended { return .outdated }
        return .current
    }
}

/// A file the app downloads and verifies itself.
struct ToolDownload: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        /// An installer package that must also carry Apple's notarized signature.
        case applePackage
        /// A bare executable, trusted by its SHA-256 alone.
        case binary
    }

    let url: URL
    /// Lowercase hex.
    let sha256: String
    let sizeBytes: Int64
    let kind: Kind
}

enum ToolState: Sendable, Equatable {
    case missing
    /// Older than the app can work with.
    case belowMinimum
    /// Works, but older than the version this app release is built and tested with.
    case outdated
    case current
    /// Installed, but `--version` didn't answer.
    case unknownVersion

    var needsAttention: Bool { self == .missing || self == .belowMinimum }
}
