import SwiftUI

// MARK: - List rows

/// Which text field of which list row has the keyboard focus.
struct RowFocus: Hashable {
    enum Column: Hashable { case key, value }
    var row: UUID
    var column: Column
}

/// A list field as rows of a form section, like the DNS servers list in System
/// Settings: one row per entry, then a bar with + and − (removing the selected row) and,
/// when given, a menu of entries to add.
struct KeyValueRows: View {
    struct Suggestion: Identifiable {
        var id: String { title }
        var title: String
        var entry: KeyValueEntry
    }

    @Binding var entries: [KeyValueEntry]
    let keyPrompt: String
    /// The value column's placeholder for a row's key; nil shows one column only.
    let valuePrompt: ((String) -> String)?
    let emptyText: String
    @Binding var selectedRow: UUID?
    var focus: FocusState<RowFocus?>.Binding
    var suggestions: [Suggestion] = []
    var suggestionsTitle = ""
    /// Shows a "Choose File…" button that fills the selected row's value.
    var chooseFile: (() -> Void)?
    var chooseFileTitle = "Choose File…"
    var chooseFileHelp = "Use a file for the selected secret, or add one"

    private var selectedIndex: Int? {
        entries.firstIndex { $0.id == selectedRow }
    }

    var body: some View {
        if entries.isEmpty {
            Text(emptyText)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        ForEach($entries) { $entry in
            row($entry)
        }
        bar
    }

    private func row(_ entry: Binding<KeyValueEntry>) -> some View {
        let id = entry.wrappedValue.id
        return HStack(spacing: 10) {
            TextField("Name", text: entry.key, prompt: Text(keyPrompt))
                .focused(focus, equals: RowFocus(row: id, column: .key))
                .frame(maxWidth: valuePrompt == nil ? .infinity : 220, alignment: .leading)
            if let valuePrompt {
                Divider()
                TextField("Value", text: entry.value, prompt: Text(valuePrompt(entry.wrappedValue.key)))
                    .focused(focus, equals: RowFocus(row: id, column: .value))
                    .truncationMode(.head)
            }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .font(.body.monospaced())
        .contentShape(Rectangle())
        .onTapGesture { selectedRow = id }
        .listRowBackground(selectedRow == id ? Color.accentColor.opacity(0.14) : nil)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            Button {
                add(KeyValueEntry())
            } label: {
                Image(systemName: "plus").frame(width: 22, height: 18)
            }
            .help("Add a row")
            Divider().frame(height: 14)
            Button {
                remove()
            } label: {
                Image(systemName: "minus").frame(width: 22, height: 18)
            }
            .disabled(selectedIndex == nil)
            .help("Remove the selected row")
            if let chooseFile {
                Divider().frame(height: 14)
                Button(chooseFileTitle, action: chooseFile)
                    .help(chooseFileHelp)
            }
            Spacer()
            if !suggestions.isEmpty {
                Menu(suggestionsTitle) {
                    ForEach(suggestions) { suggestion in
                        Button(suggestion.title) { add(suggestion.entry, focusValue: true) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .buttonStyle(.borderless)
    }

    private func add(_ entry: KeyValueEntry, focusValue: Bool = false) {
        var entry = entry
        entry.id = UUID()
        entries.append(entry)
        selectedRow = entry.id
        let column: RowFocus.Column = focusValue && valuePrompt != nil ? .value : .key
        // The field exists only after this update.
        DispatchQueue.main.async { focus.wrappedValue = RowFocus(row: entry.id, column: column) }
    }

    private func remove() {
        guard let index = selectedIndex else { return }
        entries.remove(at: index)
        guard !entries.isEmpty else {
            selectedRow = nil
            return
        }
        selectedRow = entries[min(index, entries.count - 1)].id
    }
}
