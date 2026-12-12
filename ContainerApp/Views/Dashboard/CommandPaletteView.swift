import SwiftUI

/// The ⌘K command palette: type to find a page, an action, or a container, image or
/// Compose project and what to do with it; ↑ ↓ to choose, Return to run.
struct CommandPaletteView: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    /// Shows the dashboard's Pull Image sheet, which belongs to the window.
    var pullImage: () -> Void

    @State private var query = ""
    @State private var selection: PaletteCommand.ID?
    @FocusState private var isSearchFocused: Bool

    /// The most rows listed; typing narrows the rest down.
    private static let rowLimit = 60

    var body: some View {
        let results = Array(CommandPalette.filter(CommandPalette.commands(for: model), query: query)
            .prefix(Self.rowLimit))

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search pages, actions, containers and images", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFocused)
                    .onSubmit { run(results.first { $0.id == selection } ?? results.first) }
                    .onKeyPress(.downArrow) {
                        move(by: 1, in: results)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        move(by: -1, in: results)
                        return .handled
                    }
            }
            .padding(14)

            Divider()

            if results.isEmpty {
                Text("Nothing matches “\(query)”.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(results, selection: $selection) { command in
                        PaletteRow(command: command)
                            .tag(command.id)
                            .id(command.id)
                            .contentShape(Rectangle())
                            .onTapGesture { run(command) }
                    }
                    .listStyle(.plain)
                    .onChange(of: selection) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .frame(width: 560, height: 420)
        .onAppear { isSearchFocused = true }
        .onChange(of: query) {
            selection = CommandPalette.filter(CommandPalette.commands(for: model), query: query).first?.id
        }
        .task { selection = results.first?.id }
        .onExitCommand { dismiss() }
    }

    private func move(by offset: Int, in results: [PaletteCommand]) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selection } ?? -1
        selection = results[max(0, min(results.count - 1, current + offset))].id
    }

    private func run(_ command: PaletteCommand?) {
        guard let command else { return }
        dismiss()
        switch command.action {
        case .openSettings: openSettings()
        case .pullImage:
            model.sidebarSelection = .images
            pullImage()
        case .addComposeProject:
            model.sidebarSelection = .compose
            ComposeProjectPanel.add(model: model)
        default:
            Task { await model.perform(command.action) }
        }
    }
}

private struct PaletteRow: View {
    let command: PaletteCommand

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: command.systemImage)
                .frame(width: 20)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(command.title)
                    .lineLimit(1)
                if let subtitle = command.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let shortcut = command.shortcut {
                Text(shortcut)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The Go menu: the command palette and keyboard shortcuts for each page and for the
/// container panel's tabs. Opens the dashboard first when it's closed.
struct GoCommands: Commands {
    let model: ContainersViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Go") {
            Button("Command Palette…") {
                showDashboard()
                model.isCommandPalettePresented = true
            }
            .keyboardShortcut("k")

            Divider()

            ForEach(Array(CommandPalette.sections.enumerated()), id: \.element) { index, section in
                Button(section.displayName) {
                    showDashboard()
                    model.sidebarSelection = section
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }

            Divider()

            ForEach(Array(ContainerDetailTab.allCases.enumerated()), id: \.element) { index, tab in
                Button("Container \(tab.displayName)") {
                    showDashboard()
                    if ![.all, .running, .stopped].contains(model.sidebarSelection) {
                        model.sidebarSelection = .all
                    }
                    model.detailTab = tab
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
            }
        }
    }

    private func showDashboard() {
        openWindow(id: "containers-window")
        NSApp.activate()
    }
}
