import SwiftUI

/// Images section of the dashboard.
/// Shown inside a `SystemStatusGate` so the container core must be running
/// before this view appears.  Mirrors the structure of `containerListContent`
/// in `ContainerContentView`.
struct ImagesView: View {
    @Environment(ContainersViewModel.self) private var model

    /// The image currently pending a delete confirmation.
    /// The image the Tag sheet is naming.

    var body: some View {
        @Bindable var model = model
        // GeometryReader is required here because VSplitView (NSSplitView-backed) sizes
        // itself to the measured fitting/ideal width of its pane content rather than
        // honouring an offered width.  Wrapping with `.frame(maxWidth: .infinity)` merely
        // centres the narrow split view; passing the explicit geometry size forces it to
        // actually fill the available space.  Do NOT replace with maxWidth: .infinity —
        // that regresses to the narrow layout when nothing is selected in the bottom pane.
        GeometryReader { geometry in
        VSplitView {
            // MARK: Top pane — banners + table
            VStack(spacing: 0) {
                if let message = model.errorMessage {
                    ErrorBannerView(message: message) {
                        model.errorMessage = nil
                    }
                }

                PruneSummaryBanner()
                ImageTransferBanner()
                ImageBuildBanner()
                ImageResultBanner()

                if model.images.isEmpty {
                    EmptyStateView(
                        title: "No Images",
                        systemImage: "externaldrive",
                        description: "No container images are available locally."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.sortedImages.isEmpty {
                    ContentUnavailableView.search(text: model.imageSearchText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                    Table(model.sortedImages, selection: $model.selectedImageID, sortOrder: $model.imageSortOrder) {
                        // Name: no .width modifier → flexible, absorbs all remaining
                        // space after the fixed-width columns are measured.  This is
                        // what makes the table fill the pane horizontally; a column
                        // with no constraint is the only one the layout engine treats
                        // as truly resizable to fill the parent.
                        TableColumn("Name", value: \.displayName) { image in
                            HStack(spacing: 4) {
                                Text(image.displayName)
                                    .fontWeight(.medium)
                                if model.updateOutcome(for: image) == .updateAvailable {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .foregroundStyle(.blue)
                                        .help("The registry has a newer image for this tag")
                                        .accessibilityLabel("Update available")
                                }
                            }
                        }

                        TableColumn("Tag", sortUsing: KeyPathComparator(\.tag)) { image in
                            Text(image.tag ?? "–")
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 60, ideal: 80)

                        TableColumn("Size", sortUsing: KeyPathComparator(\.sizeBytes)) { image in
                            Text(formattedSize(image.sizeBytes))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .width(min: 70, ideal: 90)

                        // Created: also unconstrained so it can share any leftover
                        // horizontal space with Name, keeping date text readable.
                        TableColumn("Created", sortUsing: KeyPathComparator(\.createdAt)) { image in
                            Text(formattedDate(image.createdAt))
                                .foregroundStyle(.secondary)
                        }

                        TableColumn("Arch", value: \.displayArchitectures) { image in
                            Text(image.displayArchitectures)
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 60, ideal: 80)

                        TableColumn("In Use", value: \.inUseSortKey) { image in
                            if image.isInUse {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityLabel("In use")
                            } else {
                                Text("–")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Not in use")
                            }
                        }
                        .width(min: 50, ideal: 60)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Scroll to an image another view asked to show (e.g. a container's image).
                    .onAppear { reveal(with: proxy) }
                    .onChange(of: model.imageToReveal) { reveal(with: proxy) }
                    .contextMenu(forSelectionType: String.self) { ids in
                        if let id = ids.first, let image = model.images.first(where: { $0.id == id }) {
                            Button("Inspect") {
                                model.selectedImageID = image.id
                            }

                            Button("Run…") { model.openRunSheet(image: image.reference) }
                                .disabled(model.systemStatus != .running)

                            Divider()

                            if model.buildRecipe(for: image) != nil {
                                Button("Rebuild") { Task { await model.rebuild(image) } }
                                    .disabled(model.systemStatus != .running || model.imageBuild?.isRunning == true)
                                Button("Edit Build…") { model.editBuild(of: image) }
                                    .disabled(model.imageBuild?.isRunning == true)
                            }
                            Button("Tag…") { model.imageToTag = image }
                            if model.updateOutcome(for: image) == .updateAvailable {
                                Button("Pull Update") { Task { await model.pullUpdate(for: image) } }
                                    .disabled(model.imageTransfer != nil)
                            }
                            Button("Push") { Task { await model.pushImage(image) } }
                                .disabled(model.imageTransfer != nil)
                            Button("Save…") { ImageArchivePanel.save([image], model: model) }
                                .disabled(model.imageTransfer != nil)

                            Divider()

                            Button("Delete…", role: .destructive) {
                                model.imageToDelete = image
                            }
                        }
                    } primaryAction: { ids in
                        if let id = ids.first {
                            model.selectedImageID = id
                        }
                    }
                    }
                }
            }

            // MARK: Bottom pane — detail panel or hint
            Group {
                if let selected = model.selectedImage {
                    ImageDetailPanel(image: selected, onTag: { model.imageToTag = selected }) { model.imageToDelete = selected }
                } else {
                    ContentUnavailableView(
                        "No Image Selected",
                        systemImage: "externaldrive.fill",
                        description: Text("Select an image from the list above to view its details.")
                    )
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220, idealHeight: 280)
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
        } // GeometryReader
        .sheet(item: Binding(get: { model.imageToTag }, set: { model.imageToTag = $0 })) { image in
            TagImageSheet(image: image)
        }
        .confirmationDialog(deleteDialogTitle, isPresented: isShowingDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let image = model.imageToDelete {
                    Task { await model.deleteImage(image) }
                }
                model.imageToDelete = nil
            }
            Button("Cancel", role: .cancel) {
                model.imageToDelete = nil
            }
        } message: {
            Text(deleteDialogMessage)
        }
    }

    // MARK: Confirmation dialog helpers

    private var isShowingDeleteConfirmation: Binding<Bool> {
        Binding(
            get: { model.imageToDelete != nil },
            set: { if !$0 { model.imageToDelete = nil } }
        )
    }

    private var deleteDialogTitle: String {
        guard let image = model.imageToDelete else { return "Delete Image?" }
        return "Delete \"\(image.displayName)\"?"
    }

    private var deleteDialogMessage: String {
        guard let image = model.imageToDelete else { return "" }
        if image.isInUse {
            return "\(image.displayName) is used by a container. Deleting it may break that container."
        }
        return "This image will be permanently removed from local storage."
    }

    // MARK: Formatting helpers

    /// Scrolls to `model.imageToReveal`, then clears it.
    private func reveal(with proxy: ScrollViewProxy) {
        guard let id = model.imageToReveal else { return }
        withAnimation { proxy.scrollTo(id, anchor: .center) }
        model.imageToReveal = nil
    }

    private func formattedSize(_ bytes: Int64?) -> String {
        guard let bytes else { return "–" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return "–" }
        return date.formatted(.relative(presentation: .named))
    }

}
