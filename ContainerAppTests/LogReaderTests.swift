import Foundation
import Testing
@testable import ContainerApp

@Suite("Log reader")
struct LogReaderTests {

    /// A scratch log file and a way to append to it.
    private final class LogFile {
        let url = FileManager.default.temporaryDirectory.appending(path: "log-\(UUID().uuidString).log")
        init(_ text: String) throws { try text.write(to: url, atomically: true, encoding: .utf8) }
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        func replace(_ text: String) throws { try text.write(to: url, atomically: true, encoding: .utf8) }
        func read(after offset: UInt64?, tail: Int = 100) throws -> LogChunk {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            return try LogReader.read(handle, after: offset, tail: tail)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    @Test("The first read returns the last N non-empty lines")
    func lastLines() throws {
        let log = try LogFile("one\ntwo\n\nthree\nfour\n")
        let chunk = try log.read(after: nil, tail: 2)
        #expect(chunk.lines == ["three", "four"])
        #expect(chunk.partialLine == nil)
        #expect(!chunk.restarted)
    }

    @Test("Reading on returns only what was added since")
    func follows() throws {
        let log = try LogFile("one\ntwo\n")
        let first = try log.read(after: nil)
        try log.append("three\nfour\n")
        let second = try log.read(after: first.offset)
        #expect(second.lines == ["three", "four"])
        #expect(try log.read(after: second.offset).lines.isEmpty)
    }

    @Test("A line still being written comes back until it's complete")
    func partialLine() throws {
        let log = try LogFile("one\ntw")
        let first = try log.read(after: nil)
        #expect(first.lines == ["one"])
        #expect(first.partialLine == "tw")
        try log.append("o\nthree")
        let second = try log.read(after: first.offset)
        #expect(second.lines == ["two"])
        #expect(second.partialLine == "three")
    }

    @Test("A shorter file starts over from its tail")
    func restart() throws {
        let log = try LogFile("one\ntwo\nthree\n")
        let first = try log.read(after: nil)
        try log.replace("fresh\n")
        let second = try log.read(after: first.offset)
        #expect(second.restarted)
        #expect(second.lines == ["fresh"])
    }

    @Test("The tail spans many lines and drops the cut first line")
    func longTail() throws {
        let lines = (1...5000).map { "line \($0)" }
        let log = try LogFile(lines.joined(separator: "\n") + "\n")
        let chunk = try log.read(after: nil, tail: 300)
        #expect(chunk.lines == Array(lines.suffix(300)))
    }

    @Test("An empty log yields no lines")
    func emptyLog() throws {
        let log = try LogFile("")
        let chunk = try log.read(after: nil)
        #expect(chunk.lines.isEmpty && chunk.partialLine == nil && chunk.offset == 0)
    }
}
