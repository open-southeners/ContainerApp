import SwiftUI
import AppKit

/// The value of a detail row that does something when clicked: copies itself,
/// opens a page or a folder, or shows another item. An icon on its right says
/// what, and turns into a checkmark for a moment after a copy.
struct ActionValueButton: View {
    let text: String
    var monospaced = false
    let systemImage: String
    let help: String
    /// Show a checkmark after the click, for actions with nothing else to see.
    var confirms = false
    let action: () -> Void

    @State private var isHovering = false
    @State private var isConfirmed = false

    var body: some View {
        Button {
            action()
            guard confirms else { return }
            isConfirmed = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                isConfirmed = false
            }
        } label: {
            HStack(spacing: 6) {
                Text(text)
                    .font(monospaced ? .system(.body, design: .monospaced) : .body)
                    .multilineTextAlignment(.trailing)
                    .underline(isHovering)
                Image(systemName: isConfirmed ? "checkmark" : systemImage)
                    .imageScale(.small)
                    .foregroundStyle(isConfirmed ? AnyShapeStyle(.green) : isHovering ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help(help)
        .accessibilityHint(help)
    }
}

extension ActionValueButton {
    /// Copies `value` (by default the shown text) to the clipboard.
    static func copy(_ text: String, value: String? = nil, monospaced: Bool = false, what: String) -> ActionValueButton {
        ActionValueButton(text: text, monospaced: monospaced, systemImage: "doc.on.doc", help: "Copy \(what)", confirms: true) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value ?? text, forType: .string)
        }
    }

    /// Opens `url` in the default browser.
    static func openInBrowser(_ text: String, url: URL) -> ActionValueButton {
        ActionValueButton(text: text, monospaced: true, systemImage: "safari", help: "Open \(url.absoluteString) in your browser") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens a folder in Finder, or shows a file selected in its folder.
    static func showInFinder(_ text: String, url: URL) -> ActionValueButton {
        ActionValueButton(text: text, monospaced: true, systemImage: "folder", help: "Show in Finder") {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
               isDirectory.boolValue {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }
}
