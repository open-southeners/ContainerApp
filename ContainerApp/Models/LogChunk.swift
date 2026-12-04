import Foundation

/// Which of a container's logs to read.
enum LogSource: String, Sendable, Hashable, CaseIterable {
    /// The container's stdout and stderr (`container logs`).
    case output
    /// The VM's boot log (`container logs --boot`).
    case boot

    var displayName: String {
        switch self {
        case .output: "Output"
        case .boot: "Boot"
        }
    }
}

/// New lines read from a log, and where to read from next time.
struct LogChunk: Sendable, Equatable {
    var lines: [String]
    /// Text after the last newline: a line still being written (or the last line of
    /// a log that doesn't end in a newline). It isn't consumed, so the next read
    /// returns it again, complete or not; show it after `lines` until then.
    var partialLine: String? = nil
    /// Where the next read starts: just past the last complete line read.
    var offset: UInt64
    /// The log was rewritten or shortened since the last read (e.g. the container
    /// was recreated), so `lines` replace what was shown instead of following it.
    var restarted: Bool
}

/// Reads a log file incrementally: the last lines first, then only what was added.
/// Complete lines are consumed; a line still being written comes back as
/// `partialLine` until its newline arrives.
enum LogReader {
    /// Reads at most this much at once; a longer gap starts over from the tail.
    static let maxReadBytes: UInt64 = 4 << 20

    /// Lines after `offset`, or the last `tail` lines when `offset` is nil or no
    /// longer valid (the file is now shorter).
    static func read(_ handle: FileHandle, after offset: UInt64?, tail: Int) throws -> LogChunk {
        let size = try handle.seekToEnd()
        if let offset, offset <= size, size - offset <= maxReadBytes {
            try handle.seek(toOffset: offset)
            let data = handle.readData(ofLength: Int(size - offset))
            let (lines, consumed, partial) = completeLines(in: data)
            return LogChunk(lines: lines, partialLine: partial, offset: offset + consumed, restarted: false)
        }
        // From the tail: read back far enough for `tail` lines (at ~256 bytes a line).
        let window = min(size, max(64 << 10, UInt64(tail) * 256), maxReadBytes)
        let start = size - window
        try handle.seek(toOffset: start)
        var data = handle.readData(ofLength: Int(window))
        // Unless reading from the start, the first line is probably cut: drop it.
        if start > 0, let newline = data.firstIndex(of: 0x0A) {
            data = data[data.index(after: newline)...]
        }
        let (lines, consumed, partial) = completeLines(in: data)
        let dropped = UInt64(window) - UInt64(data.count)
        return LogChunk(
            lines: Array(lines.suffix(partial == nil ? tail : max(tail - 1, 0))),
            partialLine: partial,
            offset: start + dropped + consumed,
            restarted: offset != nil
        )
    }

    /// The non-empty lines up to the last newline in `data`, how many bytes that is,
    /// and the unfinished text after it (nil when there is none).
    static func completeLines(in data: Data) -> (lines: [String], consumed: UInt64, partial: String?) {
        let lastNewline = data.lastIndex(of: 0x0A)
        let complete = lastNewline.map { data[data.startIndex...$0] } ?? data[data.startIndex..<data.startIndex]
        let rest = data[(lastNewline.map { data.index(after: $0) } ?? data.startIndex)...]
        let lines = String(decoding: complete, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(trimCarriageReturn)
            .filter { !$0.isEmpty }
        let partial = trimCarriageReturn(Substring(String(decoding: rest, as: UTF8.self)))
        return (lines, UInt64(complete.count), partial.isEmpty ? nil : partial)
    }

    private static func trimCarriageReturn(_ line: Substring) -> String {
        line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
    }
}
