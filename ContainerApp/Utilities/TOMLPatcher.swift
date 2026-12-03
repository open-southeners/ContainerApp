import Foundation

/// Sets one `key = value` in one `[section]` of a TOML document, leaving every other
/// line (other keys, comments, blank lines, other sections) exactly as it was.
///
/// Only the plain layout the container docs use is understood: a `[section]` header
/// with `key = value` lines below it. Callers must check the result still parses to
/// the intended value (dotted keys or inline tables elsewhere would conflict).
enum TOMLPatcher {

    /// - Parameters:
    ///   - value: already rendered as TOML, e.g. `4`, `true` or `"2gb"`.
    ///   - section: the table name, e.g. `container` or `container.dns`.
    static func set(_ value: String, forKey key: String, inSection section: String, in document: String) -> String {
        var lines = document.isEmpty ? [] : document.components(separatedBy: "\n")
        // A trailing newline leaves an empty last element; keep it aside.
        let endsWithNewline = document.hasSuffix("\n")
        if endsWithNewline, !lines.isEmpty { lines.removeLast() }

        let assignment = "\(key) = \(value)"

        guard let headerIndex = lines.firstIndex(where: { tableName(of: $0) == section }) else {
            // No such table yet: append it.
            if let last = lines.last, !last.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append("")
            }
            lines.append("[\(section)]")
            lines.append(assignment)
            return lines.joined(separator: "\n") + "\n"
        }

        // The table runs until the next header.
        let bodyStart = headerIndex + 1
        let bodyEnd = lines[bodyStart...].firstIndex(where: isHeader) ?? lines.endIndex

        if let keyIndex = lines[bodyStart..<bodyEnd].firstIndex(where: { assignedKey(in: $0) == key }) {
            let indentation = lines[keyIndex].prefix { $0 == " " || $0 == "\t" }
            lines[keyIndex] = indentation + assignment
        } else {
            // After the table's last non-blank line, so blank lines between tables stay.
            let lastContent = lines[bodyStart..<bodyEnd].lastIndex {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            } ?? headerIndex
            lines.insert(assignment, at: lastContent + 1)
        }

        return lines.joined(separator: "\n") + (endsWithNewline || document.isEmpty ? "\n" : "")
    }

    /// A TOML string literal.
    static func string(_ value: String) -> String {
        "\"" + value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Line parsing

    private static func isHeader(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("[")
    }

    /// `container` for `[container]` (spaces and a trailing comment allowed); nil for
    /// anything else, including array tables (`[[…]]`).
    private static func tableName(of line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if let comment = text.firstIndex(of: "#") {
            text = String(text[..<comment]).trimmingCharacters(in: .whitespaces)
        }
        guard text.hasPrefix("["), !text.hasPrefix("[["), text.hasSuffix("]") else { return nil }
        return text.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
    }

    /// The bare key a `key = value` line assigns, or nil.
    private static func assignedKey(in line: String) -> String? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.hasPrefix("#"), let equals = text.firstIndex(of: "=") else { return nil }
        return text[..<equals].trimmingCharacters(in: .whitespaces)
    }
}
