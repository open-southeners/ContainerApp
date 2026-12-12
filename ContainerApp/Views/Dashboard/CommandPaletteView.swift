import SwiftUI

/// The ⌘K command palette: type to find a page, an action, or a container, image or
/// Compose project and what to do with it; ↑ ↓ to choose, Return to run. Floats over
/// the dashboard (`CommandPaletteOverlay`), which closes it on a click outside.
struct CommandPaletteView: View {
    @Environment(ContainersViewModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    /// Shows the dashboard's Pull Image sheet, which belongs to the window.
    var pullImage: () -> Void
    /// Closes the palette.
    var close: () -> Void = {}

    @State private var query = ""
    @State private var selection: PaletteCommand.ID?
    @FocusState private var isSearchFocused: Bool

    /// The most rows listed; typing narrows the rest down.
    private static let rowLimit = 60

    var body: some View {
        let results = Array(CommandPalette.filter(CommandPalette.commands(for: model), query: query)
            .prefix(Self.rowLimit))

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                TextField("Search pages, actions, containers and images", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title2)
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
            .padding(.horizontal, 20)
            .padding(.vertical, 18)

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
                            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .contentMargins(.vertical, 8, for: .scrollContent)
                    .onChange(of: selection) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }
        }
        .frame(width: 680, height: 520)
        .onAppear { isSearchFocused = true }
        .onChange(of: query) {
            selection = CommandPalette.filter(CommandPalette.commands(for: model), query: query).first?.id
        }
        .task { selection = results.first?.id }
        .onExitCommand { close() }
    }

    private func move(by offset: Int, in results: [PaletteCommand]) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selection } ?? -1
        selection = results[max(0, min(results.count - 1, current + offset))].id
    }

    private func run(_ command: PaletteCommand?) {
        guard let command else { return }
        close()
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

/// The palette floating over the dashboard on a light dimming layer; a click on the
/// layer, Escape or running a command closes it.
struct CommandPaletteOverlay: View {
    @Environment(ContainersViewModel.self) private var model
    var pullImage: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Close the command palette")
            CommandPaletteView(pullImage: pullImage, close: close)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator))
                .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                .padding(.top, 48)
                .padding(.horizontal, 24)
        }
        .transition(.opacity)
    }

    private func close() {
        model.isCommandPalettePresented = false
    }
}

private struct PaletteRow: View {
    let command: PaletteCommand

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: command.systemImage)
                .font(.title3)
                .frame(width: 26)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(command.title)
                    .font(.title3)
                    .lineLimit(1)
                if let subtitle = command.subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let shortcut = command.shortcut {
                Text(shortcut)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 4)
    }
}

/// The Go menu: the command palette and a keyboard shortcut for each page (the container
/// panel's tabs are in View, `MenuBarCommands`). Opens the dashboard first when it's closed.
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

        }
    }

    private func showDashboard() {
        openWindow(id: "containers-window")
        NSApp.activate()
    }
}
