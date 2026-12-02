import Foundation

/// Claude's latest words in a session, and when they were written.
struct Reply: Equatable {
    var text: String
    var at: Date
}

/// Reads Claude's latest message from a session's transcript: the last text block (never its thinking) in the
/// file's tail. Transcripts run to tens of megabytes, so only the tail is read, and only when the file has grown.
@MainActor
final class TranscriptReader {
    private var cache: [String: (size: UInt64, reply: Reply?)] = [:]
    private var checked: [String: Date] = [:]
    private static let every: TimeInterval = 2
    private static let assistant = Data("\"type\":\"assistant\"".utf8)
    private static let textBlock = Data("\"type\":\"text\"".utf8)
    private static let window: UInt64 = 512 * 1024
    private let stamps: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    func latest(_ path: String) -> Reply? {
        // A busy session's transcript grows with every tool call: look again at most every two seconds.
        if let hit = cache[path], let at = checked[path], Date().timeIntervalSince(at) < Self.every { return hit.reply }
        checked[path] = Date()
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else { return nil }
        if let hit = cache[path], hit.size == size.uint64Value { return hit.reply }
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let total = size.uint64Value
        try? handle.seek(toOffset: total > Self.window ? total - Self.window : 0)
        let data = handle.readDataToEndOfFile()
        var reply: Reply?
        // From the end; the first line may be cut by the window, and simply fails to parse.
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            // Most lines are tool calls and results, some of them large: skip those before parsing anything.
            guard line.range(of: Self.assistant) != nil, line.range(of: Self.textBlock) != nil else { continue }
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  entry["type"] as? String == "assistant",
                  let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]],
                  let text = content.last(where: { $0["type"] as? String == "text" })?["text"] as? String
            else { continue }
            let flat = Self.flatten(text)
            guard !flat.isEmpty else { continue }
            reply = Reply(text: flat, at: (entry["timestamp"] as? String).flatMap { stamps.date(from: $0) } ?? .distantPast)
            break
        }
        cache[path] = (total, reply)
        return reply
    }

    /// Markdown down to one plain line: no emphasis, code ticks, headings or bullets; paragraphs joined.
    static func flatten(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { line -> String in
            var l = line.trimmingCharacters(in: .whitespaces)
            while l.hasPrefix("#") { l.removeFirst() }
            for bullet in ["- ", "* ", "> "] where l.hasPrefix(bullet) { l.removeFirst(bullet.count) }
            return l.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
        }
        let joined = lines.filter { !$0.isEmpty && !$0.hasPrefix("|") && !$0.hasPrefix("```") }.joined(separator: "  ·  ")
        return joined.count > 600 ? String(joined.prefix(599)) + "…" : joined
    }
}
