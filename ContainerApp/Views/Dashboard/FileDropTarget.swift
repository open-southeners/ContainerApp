import AppKit
import SwiftUI

extension View {
    /// Makes the view accept compose files, Dockerfiles and project folders dragged from
    /// Finder: compose files register as Compose projects and a Dockerfile opens the Build
    /// Image sheet (see `ContainersViewModel.openFiles(_:kinds:)`). Shows why any item
    /// wasn't used.
    func fileDropTarget() -> some View {
        modifier(FileDropTargetModifier())
    }
}

private struct FileDropTargetModifier: ViewModifier {
    @Environment(ContainersViewModel.self) private var model

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                guard model.openFiles(urls) != nil else { return false }
                // Accepting a drop doesn't bring the app forward the way a click does.
                NSApp.activate()
                return true
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .overlay {
                if isTargeted {
                    FileDropOverlay()
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = model.fileDropNotice {
                    FileDropNoticeBanner(message: notice)
                }
            }
            .task(id: model.fileDropNotice) {
                // Fades the notice out; a newer one restarts the wait.
                guard model.fileDropNotice != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                model.fileDropNotice = nil
            }
            .animation(.easeInOut(duration: 0.15), value: isTargeted)
            .animation(.easeInOut(duration: 0.2), value: model.fileDropNotice)
    }
}

/// Shown over the whole window while files are dragged over it. Doesn't take hits, so the drop
/// still reaches the view underneath.
private struct FileDropOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.2)
            VStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                Text("Drop to add a Compose project or build an image")
                    .font(.headline)
                Text("A compose.yaml, a Dockerfile, or the folder that holds one")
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
private struct FileDropNoticeBanner: View {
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
