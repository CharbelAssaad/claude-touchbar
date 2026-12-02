import Foundation

/// Every live session, most urgent first, and today's totals.
struct Snapshot {
    var sessions: [SessionState]
    var today: DayStats
}

enum Store {
    /// Done for longer than this, a session has nothing left to say.
    static let doneFor: TimeInterval = 15 * 60
    /// Untouched for longer than this, a session file is a leftover (Claude Code quit without its SessionEnd).
    static let staleAfter: TimeInterval = 6 * 3600

    /// With no event for this long, a working session was interrupted (Esc, a closed terminal): no hook says so.
    /// A tool gets longer, as a test suite or a build can run for minutes in silence.
    /// Waiting too: Esc at a permission prompt sends no event either (none came in the 100 s after, in a test). A
    /// request the hook still holds keeps it.
    static func stalled(_ phase: Phase) -> TimeInterval? {
        switch phase {
        case .thinking: 8 * 60
        case .compacting: 10 * 60
        case .waiting: 15 * 60
        case .tool: 30 * 60
        case .idle, .done: nil
        }
    }

    static func load(now: Date = Date()) -> Snapshot {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Paths.sessions, includingPropertiesForKeys: nil)) ?? []
        var sessions: [SessionState] = []
        for url in files where url.pathExtension == "json" {
            guard var s = Coding.read(SessionState.self, from: url) else { continue }
            let age = now.timeIntervalSince(s.updatedAt)
            if age > staleAfter {
                try? fm.removeItem(at: url)
                try? fm.removeItem(atPath: url.path + ".lock")
                continue
            }
            // A request the hook still holds keeps the session waiting, whatever a parallel tool call wrote since; one it
            // no longer holds (answered in the terminal, the hook stopped) is no question for the Touch Bar.
            if let ask = s.ask { if ask.isOpen { s.phase = .waiting } else { s.ask = nil } }
            if s.phase == .done, age > doneFor { s.phase = .idle }
            if let limit = stalled(s.phase), age > limit, s.ask == nil { s.phase = .idle }
            sessions.append(s)
        }
        sessions.sort { a, b in
            let (ra, rb) = (rank(a, now), rank(b, now))
            if ra != rb { return ra < rb }
            // Two asking for you: the one that asked first stays in front, so its Allow and Deny keep still.
            if a.phase == .waiting { return (a.ask?.at ?? a.updatedAt) < (b.ask?.at ?? b.updatedAt) }
            return a.updatedAt > b.updatedAt
        }
        return Snapshot(sessions: sessions, today: Coding.read(DayStats.self, from: Paths.day(now)) ?? DayStats())
    }

    /// Asking for you first; a turn that just ended, for a few seconds, so its finish is seen; then working, done, idle.
    static func rank(_ s: SessionState, _ now: Date) -> Int {
        switch s.phase {
        case .waiting: 0
        case .done where now.timeIntervalSince(s.updatedAt) < justFinished: 1
        case .tool, .thinking, .compacting: 2
        case .done: 3
        case .idle: 4
        }
    }

    static let justFinished: TimeInterval = 10
}
