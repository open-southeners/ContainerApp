import SwiftUI
import AppKit

/// The About window: the app's version over a dark header, then the version of
/// every part of the container system it works with, and links to the release
/// notes, the open-source acknowledgments and the project.
struct AboutView: View {
    static let windowID = "about"

    @Environment(ContainersViewModel.self) private var model

    private let linked = LinkedPackageVersions.load()

    var body: some View {
        VStack(spacing: 0) {
            AboutHeader()
            components
            Divider()
            footer
        }
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
        .ignoresSafeArea(edges: .top)
        .task { await model.loadAboutVersions() }
    }

    // MARK: Components

    private var versions: ContainerComponentVersions? { model.componentVersions }

    /// The system parts read through the container services, so they're unknown
    /// while those aren't running.
    private func systemValue(_ value: String?) -> ComponentRow.Value {
        guard let versions else { return .loading }
        if let value { return .version(value) }
        return versions.services == nil ? .unavailable("Not running") : .unavailable("Unknown")
    }

    private func installedValue(_ value: String?) -> ComponentRow.Value {
        guard versions != nil else { return .loading }
        return value.map(ComponentRow.Value.version) ?? .unavailable("Not installed")
    }

    private var components: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leading, horizontalSpacing: 48, verticalSpacing: 14) {
                GridRow {
                    ComponentRow(symbol: "server.rack", name: "Services", value: systemValue(versions?.services),
                                 help: "container-apiserver, which runs containers and images")
                    ComponentRow(symbol: "terminal", name: "CLI", value: installedValue(versions?.cli),
                                 help: "The container command-line tool")
                }
                GridRow {
                    ComponentRow(symbol: "shippingbox", name: "Containerization", value: systemValue(versions?.containerization),
                                 help: "The virtualization framework the running system uses, from its init image")
                    ComponentRow(symbol: "cpu", name: "Kernel", value: systemValue(versions?.kernel),
                                 help: "The default Linux kernel containers boot")
                }
                GridRow {
                    ComponentRow(symbol: "hammer", name: "Builder", value: systemValue(versions?.builder),
                                 help: "The image builder container build uses")
                    ComponentRow(symbol: "square.stack.3d.up", name: "Compose", value: installedValue(model.aboutComposeVersion),
                                 help: "container-compose")
                }
            }
            if let client = linked.containerClient {
                Text(builtWithText(client: client, containerization: linked.containerization))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 36)
        .padding(.vertical, 26)
    }

    private func builtWithText(client: String, containerization: String?) -> String {
        let containerizationPart = containerization.map { " and containerization \($0)" } ?? ""
        return "This app talks to the container services with the container \(client) client\(containerizationPart)."
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 10) {
            HStack(spacing: 28) {
                Link("Release Notes", destination: AboutInfo.releaseNotesURL)
                Button("Acknowledgments") {
                    if let url = AboutInfo.noticesURL { NSWorkspace.shared.open(url) }
                }
                .disabled(AboutInfo.noticesURL == nil)
                Link("GitHub", destination: AboutInfo.repositoryURL)
                ToolchainSetupButton(title: "Check Tools…")
                    .help("Installs or updates container and container-compose")
                Button("Copy Versions") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(versionReport, forType: .string)
                }
                .help("Copies every version as text, for a bug report")
            }
            .buttonStyle(.link)

            if let copyright = AboutInfo.copyright {
                Text(copyright)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }

    /// Every version as plain lines.
    private var versionReport: String {
        func line(_ name: String, _ value: String?) -> String { "\(name): \(value ?? "not available")" }
        return [
            line("Container", AboutInfo.versionText),
            line("Services", versions?.services),
            line("CLI", versions?.cli),
            line("Containerization", versions?.containerization),
            line("Kernel", versions?.kernel),
            line("Builder", versions?.builder),
            line("Compose", model.aboutComposeVersion),
            line("container client", linked.containerClient),
            line("containerization client", linked.containerization),
            line("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
        ].joined(separator: "\n")
    }
}

// MARK: - Header

/// The app icon, name and version on a dark gradient, with a stack of shaded
/// isometric blocks on the right.
private struct AboutHeader: View {
    var body: some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.20, blue: 0.23), Color(red: 0.05, green: 0.05, blue: 0.06)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )

            ShadedBlocks()
                .accessibilityHidden(true)

            HStack(spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 84, height: 84)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Container")
                        .font(.system(size: 34, weight: .semibold))
                    Text("Version \(AboutInfo.versionText)")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.75))
                        .textSelection(.enabled)
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, 36)
            .padding(.top, 20)
        }
        .frame(height: 200)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Shaded blocks

/// A stack of isometric blocks in three greys (light top, mid left, dark right),
/// drawn back to front so nearer blocks cover farther ones. It runs off the
/// header's bottom edge on purpose.
private struct ShadedBlocks: View {
    /// Block positions on the grid: x runs down-right, y down-left, z up.
    private static let blocks: [(x: Int, y: Int, z: Int)] = [
        (0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0), (0, 1, 1), (1, 0, 1),
        (2, 0, 0), (0, 2, 0), (0, 0, 2), (2, 1, 0), (1, 2, 1), (0, 1, 2), (1, 1, 2),
    ]

    /// Edge length of one block, in points.
    private let size: CGFloat = 36
    /// Where the grid's origin sits in the header, in points.
    private let origin = CGPoint(x: 496, y: 144)

    private static let top = Color(red: 0.94, green: 0.94, blue: 0.95)
    private static let left = Color(red: 0.59, green: 0.59, blue: 0.61)
    private static let right = Color(red: 0.33, green: 0.33, blue: 0.36)

    var body: some View {
        Canvas { context, _ in
            let ordered = Self.blocks.sorted { ($0.x + $0.y + $0.z, $0.z) < ($1.x + $1.y + $1.z, $1.z) }
            for block in ordered {
                func corner(_ dx: Int, _ dy: Int, _ dz: Int) -> CGPoint {
                    project(x: block.x + dx, y: block.y + dy, z: block.z + dz)
                }
                context.fill(face([corner(0, 0, 1), corner(1, 0, 1), corner(1, 1, 1), corner(0, 1, 1)]), with: .color(Self.top))
                context.fill(face([corner(0, 1, 0), corner(1, 1, 0), corner(1, 1, 1), corner(0, 1, 1)]), with: .color(Self.left))
                context.fill(face([corner(1, 0, 0), corner(1, 1, 0), corner(1, 1, 1), corner(1, 0, 1)]), with: .color(Self.right))
            }
        }
    }

    /// Isometric projection: 30° axes, one grid step = `size` points.
    private func project(x: Int, y: Int, z: Int) -> CGPoint {
        let cos30 = cos(CGFloat.pi / 6)
        return CGPoint(
            x: origin.x + CGFloat(x - y) * cos30 * size,
            y: origin.y + CGFloat(x + y) * 0.5 * size - CGFloat(z) * size
        )
    }

    private func face(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}

// MARK: - Component row

private struct ComponentRow: View {
    enum Value: Equatable {
        case loading
        case version(String)
        case unavailable(String)
    }

    let symbol: String
    let name: String
    let value: Value
    let help: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 26)
            Text(name + ":")
            switch value {
            case .loading:
                ProgressView().controlSize(.small)
            case .version(let version):
                Text(version)
                    .monospacedDigit()
                    .textSelection(.enabled)
            case .unavailable(let reason):
                Text(reason).foregroundStyle(.tertiary)
            }
        }
        .font(.title3)
        .frame(minWidth: 230, alignment: .leading)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - App info

enum AboutInfo {
    static let repositoryURL = URL(string: "https://github.com/open-southeners/ContainerApp")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// `1.4.0`, or `1.4.0 (build)` when the build number differs from the version.
    static var versionText: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard let build, build != version else { return version }
        return "\(version) (\(build))"
    }

    static var releaseNotesURL: URL {
        repositoryURL.appending(path: "releases/tag/\(version)")
    }

    static var copyright: String? {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
    }

    static var noticesURL: URL? {
        Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")
    }
}

// MARK: - Menu command

/// "About Container" in the app menu, opening `AboutView` instead of the standard panel.
struct AboutCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Container") {
            openWindow(id: AboutView.windowID)
            NSApp.activate()
        }
    }
}
