import Foundation

/// A dotted version number (`1.7.1`), compared numerically part by part. Anything
/// after the numbers (`-beta.1`, Homebrew's `_3` revision) is ignored, so `1.7.1_3`
/// equals `1.7.1`; missing parts count as 0, so `1.7` equals `1.7.0`.
struct ToolVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    let parts: [Int]

    init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let core = trimmed.hasPrefix("v") ? trimmed.dropFirst() : Substring(trimmed)
        var parts: [Int] = []
        for piece in core.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = piece.prefix(while: \.isNumber)
            guard let value = Int(digits) else { break }
            parts.append(value)
            // `1_3`, `1-beta`: the version ends here.
            if digits.count != piece.count { break }
        }
        guard !parts.isEmpty else { return nil }
        self.parts = parts
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    static func == (lhs: ToolVersion, rhs: ToolVersion) -> Bool {
        compare(lhs, rhs) == 0
    }

    func hash(into hasher: inout Hasher) {
        var trimmed = parts
        while trimmed.last == 0 { trimmed.removeLast() }
        hasher.combine(trimmed)
    }

    static func < (lhs: ToolVersion, rhs: ToolVersion) -> Bool {
        compare(lhs, rhs) < 0
    }

    private static func compare(_ lhs: ToolVersion, _ rhs: ToolVersion) -> Int {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }
        return 0
    }
}

/// Picks which of several installed copies of a tool the app uses.
enum InstalledCopyChooser {
    /// A copy found on disk, with the version it reports (nil when it didn't answer).
    struct Candidate: Sendable, Equatable {
        var url: URL
        var version: String?
    }

    /// The `container` CLI to use: the one next to the running apiserver
    /// (`<installRoot>/bin/container`, so `system stop` and the versions shown match
    /// what runs) when it's among the candidates or exists on disk; otherwise the
    /// newest copy, so a stale install never gets started over a newer one; ties keep
    /// the candidates' order.
    static func chooseContainer(
        candidates: [Candidate],
        runningInstallRoot: URL?,
        isExecutable: (URL) -> Bool
    ) -> URL? {
        if let root = runningInstallRoot {
            let sibling = root.appending(path: "bin/container").standardizedFileURL
            if candidates.contains(where: { $0.url.standardizedFileURL == sibling }) || isExecutable(sibling) {
                return sibling
            }
        }
        return newest(candidates)
    }

    /// The candidate reporting the highest version; unreadable versions sort lowest,
    /// and ties keep the first.
    static func newest(_ candidates: [Candidate]) -> URL? {
        var best: (url: URL, version: ToolVersion?)?
        for candidate in candidates {
            let version = candidate.version.flatMap(ToolVersion.init)
            guard let current = best else { best = (candidate.url, version); continue }
            switch (version, current.version) {
            case (let new?, let old?) where new > old: best = (candidate.url, version)
            case (.some, nil): best = (candidate.url, version)
            default: break
            }
        }
        return best?.url
    }
}
