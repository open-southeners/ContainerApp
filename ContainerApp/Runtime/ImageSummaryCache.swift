import Foundation
import Synchronization

/// The image rows `ContainerAPIRuntime.listImages()` has already mapped, by reference.
///
/// A row is reused while the image keeps its digest and the row is younger than
/// `maxAge`. The age limit is there because a digest doesn't cover everything a row
/// shows: pulling another platform of a multi-platform image (from a terminal, or
/// through Compose) leaves the index digest alone but adds to the row's size and
/// architectures. Such a change shows up within `maxAge`; a new image, tag or digest
/// shows up at once.
final class ImageSummaryCache: Sendable {
    static let maxAge: TimeInterval = 30

    private struct Entry {
        let digest: String
        let summary: ImageSummary
        let mappedAt: Date
    }

    private let entries = Mutex<[String: Entry]>([:])

    /// The row mapped for `reference`, if it was mapped from this `digest` and is
    /// younger than `maxAge`.
    func summary(reference: String, digest: String, now: Date = Date()) -> ImageSummary? {
        entries.withLock { entries in
            guard let entry = entries[reference], entry.digest == digest,
                  now.timeIntervalSince(entry.mappedAt) < Self.maxAge else { return nil }
            return entry.summary
        }
    }

    func store(_ summary: ImageSummary, reference: String, digest: String, now: Date = Date()) {
        entries.withLock { $0[reference] = Entry(digest: digest, summary: summary, mappedAt: now) }
    }

    /// Forgets images that are no longer listed.
    func keep(only references: Set<String>) {
        entries.withLock { $0 = $0.filter { references.contains($0.key) } }
    }

    func removeAll() {
        entries.withLock { $0.removeAll() }
    }

    var count: Int { entries.withLock { $0.count } }
}
