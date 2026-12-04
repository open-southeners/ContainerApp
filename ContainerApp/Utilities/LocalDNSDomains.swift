import Foundation

/// The local DNS domains `container system dns create` sets up: one resolver file per
/// domain in `/etc/resolver`, named `containerization.<domain>`, that sends lookups
/// under the domain to the container system's DNS server. Reading needs no privileges;
/// creating and deleting them does, so that goes through the CLI as an administrator.
enum LocalDNSDomains {
    static let resolverFolder = URL(filePath: "/etc/resolver")
    static let filePrefix = "containerization."

    /// The domains set up in `folder`, sorted.
    static func list(in folder: URL = resolverFolder) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return files
            .filter { $0.hasPrefix(filePrefix) }
            .compactMap { file in
                guard let text = try? String(contentsOf: folder.appending(path: file), encoding: .utf8) else {
                    return nil
                }
                return domain(inResolverFile: text)
            }
            .sorted()
    }

    /// The `domain` line's value in a resolver file.
    static func domain(inResolverFile text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count == 2, parts[0] == "domain" { return String(parts[1]) }
        }
        return nil
    }

    /// Lowercase DNS labels separated by dots, e.g. `test` or `dev.local`. Also what
    /// makes a name safe to pass to the shell that runs the CLI as administrator.
    static func isValid(_ domain: String) -> Bool {
        domain.count <= 253
            && domain.wholeMatch(of: /[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*/) != nil
    }
}
