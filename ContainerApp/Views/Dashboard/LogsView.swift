import SwiftUI
import AppKit

/// Logs tab: follows the container's output (or VM boot log) live, keeping the view
/// pinned to the newest line unless you scroll up. Search filters the lines; Pause
/// stops following and Resume catches up.
struct LogsView: View {
    @Environment(ContainersViewModel.self) private var model
    let container: ContainerSummary

    @State private var search = ""

    /// How often a followed log is read.
    private static let pollInterval: Duration = .seconds(1)

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Log", selection: $model.logSource) {
                    ForEach(LogSource.allCases, id: \.self) { source in
                        Text(source.displayName).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Output is what the container prints; Boot is its virtual machine's boot log")

                searchField

                Spacer(minLength: 8)

                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)

                Button {
                    model.isLogPaused.toggle()
                } label: {
                    Label(model.isLogPaused ? "Resume" : "Pause",
                          systemImage: model.isLogPaused ? "play.fill" : "pause.fill")
                }
                .help(model.isLogPaused ? "Resume following the log" : "Stop following the log")

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shownText, forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(shownText.isEmpty)
                .help(search.isEmpty ? "Copy the log" : "Copy the matching lines")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)

            Divider()

            if !model.hasReadLog {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.logLines.isEmpty, model.logPartialLine == nil {
                EmptyStateView(
                    title: "No Logs",
                    systemImage: "doc.text",
                    description: model.logSource == .output
                        ? "This container hasn't printed anything yet. New lines appear here as they're written."
                        : "There's no boot log for this container."
                )
            } else if isSearching, filteredLines.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                LogTextView(
                    text: shownText,
                    generation: model.logGeneration &+ (isSearching ? search.hashValue : 0)
                )
            }
        }
        // Read the tail at once, then follow while the tab is visible. Keyed on the
        // container and log so switching either starts over; leaving the tab cancels.
        .task(id: TaskKey(containerID: container.id, source: model.logSource)) {
            await model.followLogs(container)
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled else { return }
                await model.followLogs(container, quiet: true)
            }
        }
    }

    private struct TaskKey: Hashable {
        let containerID: String
        let source: LogSource
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal.decrease")
                .foregroundStyle(.secondary)
                .imageScale(.small)
            TextField("Filter", text: $search, prompt: Text("Filter lines"))
                .textFieldStyle(.plain)
                .frame(width: 160)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .help("Clear the filter")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 6))
    }

    // MARK: Text

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    private var filteredLines: [String] {
        ContainersViewModel.filterLog(allLines, matching: search)
    }

    private var allLines: [String] {
        model.logLines + (model.logPartialLine.map { [$0] } ?? [])
    }

    private var shownText: String {
        isSearching ? filteredLines.joined(separator: "\n") : model.logText
    }

    private var statusText: String {
        let total = allLines.count
        let lines = total == 1 ? "1 line" : "\(total.formatted()) lines"
        if isSearching {
            return "\(filteredLines.count.formatted()) of \(lines)"
        }
        if model.isLogPaused { return "Paused · \(lines)" }
        return container.state == .running && model.logSource == .output ? "Following · \(lines)" : lines
    }
}

// MARK: - Log text view

/// Selectable monospaced log text that appends new lines in place, and keeps the
/// newest line in view while you're at the bottom (scrolling up stops that, scrolling
/// back down resumes it). `generation` changes when the text starts over rather
/// than growing, so it's replaced instead of appended to.
struct LogTextView: NSViewRepresentable {
    let text: String
    let generation: Int

    final class Coordinator {
        var generation: Int?
        var shownLength = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              let storage = textView.textStorage else { return }
        let coordinator = context.coordinator
        let current = storage.string as NSString
        let wasAtBottom = isAtBottom(scrollView)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]

        let nsText = text as NSString
        let isFirst = coordinator.generation == nil
        if coordinator.generation == generation,
           nsText.length >= current.length,
           text.hasPrefix(storage.string) {
            guard nsText.length > current.length else { return }
            let added = nsText.substring(from: current.length)
            storage.append(NSAttributedString(string: added, attributes: attributes))
        } else {
            storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        coordinator.generation = generation
        coordinator.shownLength = nsText.length

        if isFirst || wasAtBottom {
            textView.scrollToEndOfDocument(nil)
        }
    }

    /// Within a line of the bottom.
    private func isAtBottom(_ scrollView: NSScrollView) -> Bool {
        guard let documentView = scrollView.documentView else { return true }
        let visible = scrollView.contentView.bounds
        return visible.maxY >= documentView.frame.height - 24
    }
}
