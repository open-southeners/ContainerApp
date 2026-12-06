import Foundation

/// How far a pull, push, save or load has got, built up from the container system's
/// progress events (the same ones the CLI draws its progress bar from).
struct ImageTransferProgress: Sendable, Hashable {
    /// One progress event, mirroring the library's `ProgressUpdateEvent` cases the
    /// app shows.
    enum Event: Sendable, Hashable {
        case description(String)
        case addSize(Int64), setSize(Int64)
        case addTotalSize(Int64), setTotalSize(Int64)
        case addItems(Int), setItems(Int)
        case addTotalItems(Int), setTotalItems(Int)
    }

    /// The current step, e.g. "Fetching image" or "Unpacking image".
    var step: String = "Starting"
    var completedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var completedItems = 0
    var totalItems = 0

    /// 0–1 when there's a total to measure against, by bytes first, else by items.
    var fraction: Double? {
        if totalBytes > 0 { return min(1, Double(completedBytes) / Double(totalBytes)) }
        if totalItems > 0 { return min(1, Double(completedItems) / Double(totalItems)) }
        return nil
    }

    /// e.g. "12.3 MB of 45.6 MB", or "3 of 8" for items; nil before any total is known.
    var detail: String? {
        if totalBytes > 0 {
            return "\(DiskSizeFormat.bytes(completedBytes)) of \(DiskSizeFormat.bytes(totalBytes))"
        }
        if totalItems > 0 { return "\(completedItems) of \(totalItems)" }
        return nil
    }

    /// Applies `events` in order. A new step starts its counters from zero, so each
    /// step's bar runs from empty to full.
    mutating func apply(_ events: [Event]) {
        for event in events {
            switch event {
            case .description(let text):
                guard text != step else { continue }
                step = text
                completedBytes = 0; totalBytes = 0
                completedItems = 0; totalItems = 0
            case .addSize(let value): completedBytes += value
            case .setSize(let value): completedBytes = value
            case .addTotalSize(let value): totalBytes += value
            case .setTotalSize(let value): totalBytes = value
            case .addItems(let value): completedItems += value
            case .setItems(let value): completedItems = value
            case .addTotalItems(let value): totalItems += value
            case .setTotalItems(let value): totalItems = value
            }
        }
    }
}

/// A pull, push, save or load the Images page shows progress for.
struct ImageTransfer: Identifiable, Sendable, Hashable {
    let id: UUID
    /// e.g. "Pulling nginx:latest".
    let title: String
    var progress = ImageTransferProgress()
}

typealias ImageProgressHandler = @Sendable (ImageTransferProgress) -> Void

/// Checks image references typed by the user before they reach the container system.
enum ImageReferenceInput {
    /// A plausible image reference: no spaces, not empty, no leading `-`, and at most
    /// one `@` (for a digest). The container system does the full parsing.
    static func isPlausible(_ reference: String) -> Bool {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-"), trimmed.count <= 512 else { return false }
        guard !trimmed.contains(where: \.isWhitespace) else { return false }
        return trimmed.filter { $0 == "@" }.count <= 1
    }
}
