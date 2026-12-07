import AppKit
import SwiftUI

extension View {
    /// Makes the view accept compose files and project folders dragged from Finder, which
    /// register as Compose projects (see `ContainersViewModel.openComposeFiles(_:)`), and
    /// shows why any item wasn't added.
    func composeFileDropTarget() -> some View {
        modifier(ComposeDropTargetModifier())
    }
}

private struct ComposeDropTargetModifier: ViewModifier {
    @Environment(ContainersViewModel.self) private var model

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                guard model.openComposeFiles(urls) != nil else { return false }
                // Accepting a drop doesn't bring the app forward the way a click does.
                NSApp.activate()
                return true
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .overlay {
                if isTargeted {
                    ComposeDropOverlay()
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = model.composeDropNotice {
                    ComposeDropRejectionBanner(message: notice)
                }
            }
            .task(id: model.composeDropNotice) {
                // Fades the notice out; a newer one restarts the wait.
                guard model.composeDropNotice != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                model.composeDropNotice = nil
            }
            .animation(.easeInOut(duration: 0.15), value: isTargeted)
            .animation(.easeInOut(duration: 0.2), value: model.composeDropNotice)
    }
}

/// Shown over the whole window while files are dragged over it. Doesn't take hits, so the drop
/// still reaches the view underneath.
private struct ComposeDropOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.2)
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                Text("Drop to add a Compose project")
                    .font(.headline)
                Text("A compose.yaml file or the folder that holds it")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// Says why a drop wasn't added; fades out on its own.
private struct ComposeDropRejectionBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(radius: 8)
        .padding(.bottom, 24)
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
