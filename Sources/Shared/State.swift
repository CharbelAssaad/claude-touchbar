import Darwin
import Foundation

/// Where the hook and the app meet: one small JSON file per Claude Code session, plus a file of totals per day.
enum Paths {
    /// `CTB_DIR` when set (the LaunchAgent sets it; the self-test points it at a temporary folder), else `touchbar` in
    /// Claude Code's folder: `CLAUDE_CONFIG_DIR`, as Claude Code itself reads it, or `~/.claude`.
    static let root: URL = {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["CTB_DIR"] { return URL(fileURLWithPath: dir, isDirectory: true) }
        let claude = env["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
        return claude.appendingPathComponent("touchbar", isDirectory: true)
    }()
    static let sessions = root.appendingPathComponent("sessions", isDirectory: true)
    static let stats = root.appendingPathComponent("stats", isDirectory: true)
    /// The Touch Bar's answers to permission requests, one small file each, read by the hook holding the request.
    static let answers = root.appendingPathComponent("answers", isDirectory: true)
    /// Written by the app while it runs: whether the hook should hold permission requests for the Touch Bar.
    static let app = root.appendingPathComponent("app.json")

    static func answer(_ askID: String) -> URL {
        answers.appendingPathComponent(String(askID.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(64)))
    }

    static func session(_ id: String) -> URL {
        // Session ids are UUIDs; anything else is reduced to safe characters.
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return sessions.appendingPathComponent((safe.isEmpty ? "unknown" : safe) + ".json")
    }

    static func day(_ date: Date = Date()) -> URL {
        stats.appendingPathComponent(dayKey(date) + ".json")
    }

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

/// What a session is doing right now.
enum Phase: String, Codable {
    /// Started, or done long enough ago that there is nothing to report.
    case idle
    /// Between tools: Claude is reading, deciding, writing its answer.
    case thinking
    /// A tool is running (`tool` and `detail` say which and on what).
    case tool
    /// Claude asked for something: a permission, usually (`message`).
    case waiting
    /// The turn ended (`lastTurnSeconds`).
    case done
    /// The conversation is being compacted.
    case compacting
}

struct SessionState: Codable {
    var id: String
    var project: String
    var cwd: String
    var branch: String?
    var phase: Phase
    var tool: String?
    var detail: String?
    var message: String?
    var turnStartedAt: Date?
    var lastTurnSeconds: Double?
    var toolCount: Int
    var editedFiles: [String]
    /// The app hosting the session (Terminal, VS Code…), so the Touch Bar can jump to it.
    var hostApp: String?
    /// The session's terminal (`/dev/ttys003`): in Terminal and iTerm2, the tab to bring forward.
    var tty: String?
    /// The session's transcript, where the app reads Claude's latest words.
    var transcript: String?
    /// The prompt that started the turn, on one line.
    var prompt: String?
    /// The turn's latest tool calls, oldest first, for the trail on the ticker.
    var recent: [Step]?
    /// A permission request the hook is holding open for the Touch Bar to answer.
    var ask: Ask?
    var updatedAt: Date
}

/// A permission request held open by the hook (`answerPermissions`): Allow and Deny on the Touch Bar answer it.
struct Ask: Codable, Equatable {
    var id: String
    /// The hook process holding it: once that is gone, so is the question.
    var pid: Int32
    var tool: String
    /// All of what the tool would do, on one line: the whole command, the file's path, the URL.
    var full: String?
    /// When Claude asked: the oldest request comes first on the Touch Bar.
    var at: Date
    /// The subagent asking, if not the main conversation (`agent_id`).
    var agent: String?

    var isOpen: Bool { pid > 0 && (kill(pid, 0) == 0 || errno == EPERM) }
}

/// The Touch Bar's answer to an `Ask`. `pass` leaves the request to Claude Code's own prompt.
enum Answer: String {
    case allow, deny, pass
}

extension SessionState {
    /// The session once its request is answered: allowed, the tool runs; denied, Claude carries on without it; left
    /// to the terminal, it still waits there. The hook writes it so, and the app shows it so before the hook has.
    mutating func take(_ answer: Answer) {
        ask = nil
        switch answer {
        case .allow: phase = .tool; message = nil
        case .deny: phase = .thinking; message = nil
        case .pass: break
        }
    }
}

/// The app, as the hook sees it (`Paths.app`).
struct AppPresence: Codable, Equatable {
    var pid: Int32
    /// Whether to hold permission requests for the Touch Bar.
    var answers: Bool
    /// For how long, in seconds, before leaving the request to Claude Code's own prompt.
    var wait: Double

    /// That process is alive and is the app: a pid left in a stale file may have gone to another process since.
    var isRunning: Bool {
        guard pid > 0, kill(pid, 0) == 0 || errno == EPERM else { return false }
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer).hasSuffix("/ClaudeTouchBar")
    }
}

struct Step: Codable, Equatable {
    var tool: String
    var detail: String?
}

/// Totals for one local day, kept by the hook on each finished turn.
struct DayStats: Codable {
    var turns = 0
    var seconds = 0.0
    var tools = 0
    var edits = 0
    var longestSeconds = 0.0
}

enum Coding {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    /// Written to a temporary file and renamed, so a reader never sees half a file.
    static func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
