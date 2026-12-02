import AppKit

enum Look {
    /// Claude's orange.
    static let coral = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    static let amber = NSColor(srgbRed: 0.96, green: 0.65, blue: 0.14, alpha: 1)
    static let amberDim = NSColor(srgbRed: 0.50, green: 0.32, blue: 0.05, alpha: 1)
    static let green = NSColor(srgbRed: 0.24, green: 0.66, blue: 0.36, alpha: 1)
    static let violet = NSColor(srgbRed: 0.50, green: 0.40, blue: 0.86, alpha: 1)
    static let red = NSColor(srgbRed: 0.78, green: 0.27, blue: 0.24, alpha: 1)
    static let slate = NSColor(white: 0.24, alpha: 1)
    static let dim = NSColor(white: 0.62, alpha: 1)

    /// What Claude is "doing" between tools.
    static let musings = ["Pondering", "Noodling", "Brewing", "Tinkering", "Conjuring", "Percolating", "Untangling", "Wrangling", "Mulling", "Scheming", "Simmering", "Clauding"]
    static let confetti = ["🎉", "✨", "🎊", "🥳"]

    static func emoji(_ tool: String?) -> String {
        switch tool {
        case "Bash": "⚡️"
        case "Read": "📖"
        case "Edit", "MultiEdit": "✏️"
        case "Write": "📝"
        case "NotebookEdit": "📓"
        case "Grep": "🔎"
        case "Glob": "🗂️"
        case "WebSearch": "🌐"
        case "WebFetch": "🌍"
        case "Task", "Agent": "🤖"
        case "TodoWrite": "📋"
        case "Skill": "🧠"
        case let t? where t.hasPrefix("mcp__"): "🔌"
        default: "🔧"
        }
    }

    static func verb(_ tool: String?) -> String {
        switch tool {
        case "Bash": "Running"
        case "Read": "Reading"
        case "Edit", "MultiEdit", "NotebookEdit": "Editing"
        case "Write": "Writing"
        case "Grep", "Glob": "Searching"
        case "WebSearch", "WebFetch": "Browsing"
        case "Task", "Agent": "Delegating"
        case "TodoWrite": "Planning"
        case "Skill": "Studying"
        case let t? where t.hasPrefix("mcp__"): "Calling"
        default: "Working"
        }
    }

    /// "42s", "3m 12s", "1h 04m".
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", (s % 3600) / 60))m"
    }

    /// A running clock: "2:14", "1:02:03".
    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        if s < 3600 { return "\(s / 60):\(String(format: "%02d", s % 60))" }
        return "\(s / 3600):\(String(format: "%02d", (s % 3600) / 60)):\(String(format: "%02d", s % 60))"
    }

    static func color(_ phase: Phase) -> NSColor {
        switch phase {
        case .waiting: amber
        case .thinking, .tool: coral
        case .compacting: violet
        case .done: green
        case .idle: dim
        }
    }
}

/// Everything the Touch Bar and the menu bar show, for one moment: a pure function of the sessions and the clock.
struct Face {
    /// How the spark moves.
    var mood: Spark.Mood
    var pill: String
    var pillColor: NSColor
    /// The spark's colour on the pill: white on a coloured pill, its own colour on a dark one.
    var pillSparkColor: NSColor
    /// What the tool is working on: "📖 worker.ts", "⚡️ bun run verify".
    var detail: String
    var detailColor: NSColor
    /// The rest of the row: Claude's latest words, else the prompt, else the day.
    var ticker: NSAttributedString
    var stats: String
    var others: NSAttributedString
    /// The project, on the Jump button.
    var project: String
    /// Beside the spark in the menu bar: the clock, "you", or nothing.
    var strip: NSAttributedString
    var canJump: Bool
    var jumpColor: NSColor?
    /// The permission request Allow and Deny answer, when the hook holds one for the Touch Bar.
    var askID: String? = nil

    /// `t` is the animation clock in seconds; `focus` the session the user tapped to; `reply` Claude's latest words
    /// in that session.
    static func make(_ snap: Snapshot, focus: Int, t: Double, now: Date, reply: Reply? = nil) -> Face {
        let pulse = Int(t * 2) % 2 == 0
        guard !snap.sessions.isEmpty else { return resting(snap.today, sessionCount: 0) }
        let index = min(max(focus, 0), snap.sessions.count - 1)
        let s = snap.sessions[index]
        let elapsed = s.turnStartedAt.map { now.timeIntervalSince($0) } ?? 0
        let files = s.editedFiles.count
        // Claude's words, if written since this turn began; before that, the prompt it is answering.
        let fresh = reply.flatMap { r in s.turnStartedAt.map { r.at >= $0.addingTimeInterval(-1) } ?? true ? r : nil }
        let context = fresh.map { said($0.text) } ?? trail(prompt: s.prompt, steps: s.recent ?? [])
        var face = Face(
            mood: .working, pill: "", pillColor: Look.slate, pillSparkColor: Look.coral,
            detail: "", detailColor: .white, ticker: context,
            stats: "⏱ \(Look.clock(elapsed))  🔧 \(s.toolCount)  ✏️ \(files)",
            others: dots(snap.sessions, except: index),
            project: s.project,
            strip: clock(elapsed),
            canJump: s.hostApp != nil, jumpColor: nil)

        switch s.phase {
        case .waiting:
            face.mood = .waiting
            face.pill = "Needs you"
            face.pillColor = pulse ? Look.amber : Look.amberDim
            face.pillSparkColor = .white
            face.detail = s.tool.map { "\(Look.emoji($0))  \(s.detail ?? $0)" } ?? ""
            let ticker = NSMutableAttributedString(string: s.message ?? "Claude is waiting for you", attributes: [.foregroundColor: Look.amber, .font: NSFont.systemFont(ofSize: 14, weight: .medium)])
            let waiting = snap.sessions.filter { $0.phase == .waiting }.count
            if let ask = s.ask {
                face.askID = ask.id
                // All of it, scrolling if long, so you see what you allow.
                if let full = ask.full, !full.isEmpty {
                    ticker.append(NSAttributedString(string: "   ·   ", attributes: [.foregroundColor: Look.dim, .font: NSFont.systemFont(ofSize: 14)]))
                    ticker.append(NSAttributedString(string: full, attributes: [.foregroundColor: NSColor.white, .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)]))
                }
                // Allow and Deny take the dots' room: in their place, how many more sessions are asking for you.
                face.others = waiting > 1 ? plain("+\(waiting - 1) waiting", Look.amber) : NSAttributedString()
            }
            face.ticker = ticker
            face.jumpColor = Look.amber
            face.strip = plain(waiting > 1 ? "\(waiting)" : "you", .white)
        case .tool:
            face.pill = Look.verb(s.tool)
            face.detail = "\(Look.emoji(s.tool))  \(s.detail ?? s.tool ?? "")"
        case .thinking:
            // A musing per session, changing every eight seconds, as Claude Code's own status line does.
            let seed = s.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
            face.pill = "\(Look.musings[(seed + Int(elapsed / 8)) % Look.musings.count])…"
            face.detail = s.tool.map { "\(Look.emoji($0))  \(s.detail ?? $0)" } ?? ""
            face.detailColor = Look.dim
        case .compacting:
            face.mood = .compacting
            face.pill = "Compacting"
            face.pillSparkColor = Look.violet
            face.detail = "🗜  making room"
            face.detailColor = Look.dim
        case .done:
            let took = s.lastTurnSeconds ?? 0
            let age = now.timeIntervalSince(s.updatedAt)
            face.mood = .done(age: age)
            // A long task earns a few seconds of confetti.
            face.pill = Settings.confettiAfter > 0 && took >= Settings.confettiAfter && age < 8 ? "\(Look.confetti[Int(t * 3) % Look.confetti.count]) Done" : "Done"
            face.pillColor = Look.green
            face.pillSparkColor = .white
            face.detail = "in \(Look.duration(took))"
            // The answer itself, whenever it was written.
            face.ticker = reply.map { said($0.text) } ?? NSAttributedString()
            face.stats = "🔧 \(s.toolCount)  ✏️ \(files)"
            face.strip = plain("done", .white)
        case .idle:
            var rest = resting(snap.today, sessionCount: snap.sessions.count)
            rest.project = face.project
            rest.others = face.others
            rest.canJump = face.canJump
            return rest
        }
        return face
    }

    /// No one working: the day so far.
    static func resting(_ today: DayStats, sessionCount: Int) -> Face {
        let day = today.turns == 0 ? "Nothing yet today" : "Today: \(today.turns) \(today.turns == 1 ? "turn" : "turns") · \(Look.duration(today.seconds)) with Claude"
        let stats = today.turns == 0 ? "" : "🔧 \(today.tools)  ✏️ \(today.edits)  🏆 \(Look.duration(today.longestSeconds))"
        return Face(
            mood: .idle, pill: "Resting", pillColor: Look.slate, pillSparkColor: Spark.color(.idle),
            detail: "", detailColor: Look.dim,
            ticker: NSAttributedString(string: sessionCount == 0 ? "No Claude Code session  ·  \(day)" : day, attributes: [.foregroundColor: Look.dim, .font: NSFont.systemFont(ofSize: 14)]),
            stats: stats, others: NSAttributedString(), project: "",
            strip: NSAttributedString(), canJump: false, jumpColor: nil)
    }

    /// Claude speaking: a speech mark, then its words.
    static func said(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString(string: "💬 ", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        out.append(NSAttributedString(string: text, attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 14)]))
        return out
    }

    /// The prompt, then the turn's steps so far: "↳ fix the tests  ·  📖 a.ts → ⚡️ bun test → ✏️ a.ts".
    static func trail(prompt: String?, steps: [Step]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        if let prompt { out.append(asked(prompt)) }
        let path = steps.map { "\(Look.emoji($0.tool)) \($0.detail ?? $0.tool)" }.joined(separator: "  →  ")
        if !path.isEmpty {
            if out.length > 0 { out.append(NSAttributedString(string: "   ·   ", attributes: [.foregroundColor: Look.dim, .font: NSFont.systemFont(ofSize: 14)])) }
            out.append(NSAttributedString(string: path, attributes: [.foregroundColor: NSColor(white: 0.85, alpha: 1), .font: NSFont.systemFont(ofSize: 14)]))
        }
        return out
    }

    /// The prompt being answered, quieter.
    static func asked(_ prompt: String) -> NSAttributedString {
        NSAttributedString(string: "↳ \(prompt)", attributes: [.foregroundColor: Look.dim, .font: NSFont.systemFont(ofSize: 14)])
    }

    /// A dot per other session, in its colour.
    static func dots(_ sessions: [SessionState], except index: Int) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, s) in sessions.enumerated() where i != index {
            out.append(NSAttributedString(string: "●", attributes: [.foregroundColor: Look.color(s.phase), .font: NSFont.systemFont(ofSize: 14)]))
        }
        if out.length > 0 { out.insert(NSAttributedString(string: "+", attributes: [.foregroundColor: Look.dim, .font: NSFont.systemFont(ofSize: 12)]), at: 0) }
        return out
    }

    static func plain(_ text: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)])
    }

    static func clock(_ seconds: Double) -> NSAttributedString {
        NSAttributedString(string: Look.clock(seconds), attributes: [.foregroundColor: NSColor.white, .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)])
    }
}
