import AppKit
import SwiftUI

extension View {
    /// Makes the view accept compose files and project folders dragged from Finder, which
    /// register as Compose projects (see `ComposeDropResolver`).
    func composeFileDropTarget() -> some View {
        modifier(ComposeDropTargetModifier())
    }
}

private struct ComposeDropTargetModifier: ViewModifier {
    @Environment(ContainersViewModel.self) private var model

    @State private var isTargeted = false
    @State private var rejection: String?
    @State private var dismissTask: Task<Void, Never>?
    /// Bumped as each drop lands, so a slow drop that finishes reading after a newer one
    /// doesn't overwrite its result.
    @State private var generation = 0

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                handleDrop(urls)
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .overlay {
                if isTargeted {
                    ComposeDropOverlay()
                }
            }
            .overlay(alignment: .bottom) {
                if let rejection {
                    ComposeDropRejectionBanner(message: rejection)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: isTargeted)
            .animation(.easeInOut(duration: 0.2), value: rejection)
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }
        generation += 1
        let current = generation
        Task {
            // Reading and parsing can be slow on a network volume: keep it off the main actor.
            let outcome = await Task.detached(priority: .userInitiated) {
                ComposeDropResolver.resolve(fileURLs)
            }.value
            guard current == generation else { return }
            if !outcome.accepted.isEmpty {
                // Accepting a drop doesn't bring the app forward the way a click does.
                NSApp.activate()
                model.addDroppedComposeProjects(outcome.accepted)
            }
            showRejection(ComposeDropResolver.message(for: outcome))
        }
        return true
    }

    private func showRejection(_ message: String?) {
        dismissTask?.cancel()
        rejection = message
        guard message != nil else { return }
        dismissTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            rejection = nil
        }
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
