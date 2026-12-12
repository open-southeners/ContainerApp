import SwiftUI

extension View {
    /// Suggests image references under a text field as it's typed: `local` references
    /// that match, then Docker Hub repositories, or a repository's tags after a `:`.
    /// `onChoose` runs when a suggestion is taken, with the text before and after.
    func imageReferenceSuggestions(
        text: Binding<String>,
        local: [String],
        onChoose: ((_ previous: String, _ chosen: String) -> Void)? = nil
    ) -> some View {
        modifier(ImageReferenceSuggestionsModifier(text: text, local: local, onChoose: onChoose))
    }
}

private struct ImageReferenceSuggestionsModifier: ViewModifier {
    @Binding var text: String
    let local: [String]
    let onChoose: ((String, String) -> Void)?
    var source: any ImageSuggestionSource = DockerHubSuggestionSource()

    @State private var remote: [ImageSuggestion] = []

    private var suggestions: [ImageSuggestion] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        return ImageSuggestions.merge(local: ImageSuggestions.local(matching: typed, in: local), remote: remote)
            .filter { $0.reference != typed }
    }

    func body(content: Content) -> some View {
        content
            .textInputSuggestions(suggestions) { suggestion in
                row(suggestion)
                    .textInputCompletion(suggestion.reference)
            }
            .onChange(of: text) { old, new in
                // Taking a suggestion replaces the text at once; typing changes a character.
                let isCompletion = abs(new.count - old.count) > 1 || !new.hasPrefix(old)
                if isCompletion, suggestionsContain(new) { onChoose?(old, new) }
            }
            .task(id: text) {
                let lookup = ImageSuggestions.lookup(for: text)
                guard lookup != .none else { remote = []; return }
                // Wait for a pause in typing before asking Docker Hub.
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let found = (try? await source.suggestions(for: lookup)) ?? []
                guard !Task.isCancelled else { return }
                remote = found
            }
    }

    private func suggestionsContain(_ reference: String) -> Bool {
        remote.contains { $0.reference == reference } || local.contains(reference)
    }

    private func row(_ suggestion: ImageSuggestion) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon(suggestion.source))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    // One line, cut in the middle: menus centre wrapped lines, and the
                    // tag at the end matters as much as the name at the start.
                    Text(suggestion.reference)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if suggestion.isOfficial {
                        Text("Official")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                if let detail = suggestion.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .help(suggestion.reference)
    }

    private func icon(_ source: ImageSuggestion.Source) -> String {
        switch source {
        case .local: "internaldrive"
        case .dockerHub: "shippingbox"
        case .tag: "tag"
        }
    }
}
