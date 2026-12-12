import Foundation

/// One suggestion for an image reference field.
struct ImageSuggestion: Identifiable, Hashable, Sendable {
    enum Source: Sendable { case local, dockerHub, tag }

    /// What the field holds once the suggestion is chosen.
    let reference: String
    let source: Source
    /// Docker Hub's description, or "On this Mac".
    var detail: String?
    var isOfficial = false

    var id: String { reference }
}

/// Suggestions for an image reference as it's typed: images on this Mac first, then
/// Docker Hub repositories, or a repository's tags once a `:` follows its name.
/// Other registries have no search, so only local images are suggested for them.
enum ImageSuggestions {
    enum Lookup: Equatable, Sendable {
        /// Search Docker Hub repositories for the text.
        case repositories(String)
        /// List tags of a Docker Hub repository (`namespace/name`) starting with the prefix;
        /// `typed` is the repository as written, kept in the completion.
        case tags(repository: String, typed: String, prefix: String)
        /// Nothing to ask Docker Hub.
        case none
    }

    static let maxLocal = 6
    static let maxRemote = 10

    /// What to ask Docker Hub for `text`.
    static func lookup(for text: String) -> Lookup {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, !text.contains("@"), !text.contains(" "), !text.hasPrefix("-") else { return .none }
        var path = text
        for prefix in ["docker.io/", "index.docker.io/", "registry-1.docker.io/"] where path.lowercased().hasPrefix(prefix) {
            path = String(path.dropFirst(prefix.count))
        }
        // A first component with a dot, a port or `localhost` is another registry.
        if path == text, let first = path.split(separator: "/", omittingEmptySubsequences: false).first,
           path.contains("/"), first.contains(".") || first.contains(":") || first == "localhost" {
            return .none
        }
        let lastSlash = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        if let colon = path[lastSlash...].firstIndex(of: ":") {
            let name = String(path[..<colon]).lowercased()
            guard !name.isEmpty, name.split(separator: "/").count <= 2 else { return .none }
            let repository = name.contains("/") ? name : "library/" + name
            let typed = String(text[..<text.index(text.endIndex, offsetBy: -path[colon...].count)])
            return .tags(repository: repository, typed: typed, prefix: String(path[path.index(after: colon)...]))
        }
        return .repositories(path)
    }

    /// Local references containing `text` (case-insensitive), those starting with it first.
    static func local(matching text: String, in references: [String]) -> [ImageSuggestion] {
        let needle = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return [] }
        let matches = references.filter { reference in
            let lowered = reference.lowercased()
            return lowered != needle && startsAPart(lowered, with: needle)
        }
        let ranked = matches.sorted { lhs, rhs in
            let l = lhs.lowercased().hasPrefix(needle), r = rhs.lowercased().hasPrefix(needle)
            return l != r ? l : lhs < rhs
        }
        return ranked.prefix(maxLocal).map { ImageSuggestion(reference: $0, source: .local, detail: "On this Mac") }
    }

    /// Whether `needle` starts `reference` or one of its parts (after `/`, `:`, `-`, `_`
    /// or `.`), so `post` finds `imresamu/postgis` but a lone `n` doesn't match every
    /// name with an n in it.
    static func startsAPart(_ reference: String, with needle: String) -> Bool {
        if reference.hasPrefix(needle) { return true }
        let separators: Set<Character> = ["/", ":", "-", "_", "."]
        var index = reference.startIndex
        while let found = reference[index...].firstIndex(where: separators.contains) {
            let next = reference.index(after: found)
            if reference[next...].hasPrefix(needle) { return true }
            index = next
        }
        return false
    }

    /// Local suggestions, then remote ones not already listed.
    static func merge(local: [ImageSuggestion], remote: [ImageSuggestion]) -> [ImageSuggestion] {
        let seen = Set(local.map(\.reference))
        return local + remote.filter { !seen.contains($0.reference) }
    }

    // MARK: Docker Hub responses

    struct SearchPage: Decodable {
        struct Result: Decodable {
            let repo_name: String
            let short_description: String?
            let is_official: Bool?
        }
        let results: [Result]
    }

    struct TagPage: Decodable {
        struct Result: Decodable { let name: String }
        let results: [Result]
    }

    /// Repositories from a search page, official images first (in Docker Hub's order otherwise).
    static func repositories(from data: Data) throws -> [ImageSuggestion] {
        let page = try JSONDecoder().decode(SearchPage.self, from: data)
        let suggestions = page.results.map {
            ImageSuggestion(
                reference: $0.repo_name, source: .dockerHub,
                detail: $0.short_description.flatMap { $0.isEmpty ? nil : $0 },
                isOfficial: $0.is_official ?? false
            )
        }
        return suggestions.filter(\.isOfficial) + suggestions.filter { !$0.isOfficial }
    }

    /// Tags from a tag page, completed as `typed:tag`.
    static func tags(from data: Data, typed: String) throws -> [ImageSuggestion] {
        try JSONDecoder().decode(TagPage.self, from: data).results.map {
            ImageSuggestion(reference: "\(typed):\($0.name)", source: .tag)
        }
    }

    /// The Docker Hub URL that answers `lookup`; nil for `.none`.
    static func url(for lookup: Lookup) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "hub.docker.com"
        switch lookup {
        case .repositories(let query):
            components.path = "/v2/search/repositories/"
            components.queryItems = [.init(name: "query", value: query), .init(name: "page_size", value: "\(maxRemote)")]
        case .tags(let repository, _, let prefix):
            let parts = repository.split(separator: "/", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            components.path = "/v2/namespaces/\(parts[0])/repositories/\(parts[1])/tags"
            components.queryItems = [
                .init(name: "page_size", value: "\(maxRemote)"), .init(name: "ordering", value: "last_updated"),
            ] + (prefix.isEmpty ? [] : [.init(name: "name", value: prefix)])
        case .none:
            return nil
        }
        return components.url
    }
}

/// Asks Docker Hub's public API (no sign-in) for repositories or tags.
protocol ImageSuggestionSource: Sendable {
    func suggestions(for lookup: ImageSuggestions.Lookup) async throws -> [ImageSuggestion]
}

struct DockerHubSuggestionSource: ImageSuggestionSource {
    func suggestions(for lookup: ImageSuggestions.Lookup) async throws -> [ImageSuggestion] {
        guard let url = ImageSuggestions.url(for: lookup) else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        switch lookup {
        case .repositories: return try ImageSuggestions.repositories(from: data)
        case .tags(_, let typed, _): return try ImageSuggestions.tags(from: data, typed: typed)
        case .none: return []
        }
    }
}
