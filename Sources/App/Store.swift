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
        return Snapshot(sessions: sorted(sessions, now: now), today: Coding.read(DayStats.self, from: Paths.day(now)) ?? DayStats())
    }

    /// Most urgent first (`rank`).
    static func sorted(_ sessions: [SessionState], now: Date) -> [SessionState] {
        sessions.sorted { a, b in
            let (ra, rb) = (rank(a, now), rank(b, now))
            if ra != rb { return ra < rb }
            // Two asking for you: the one that asked first stays in front, so its Allow and Deny keep still.
            if a.phase == .waiting { return (a.ask?.at ?? a.updatedAt) < (b.ask?.at ?? b.updatedAt) }
            return a.updatedAt > b.updatedAt
        }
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

/// What the Touch Bar shows between reads of the files: the sessions, as answers given here leave them, and the one in
/// front.
struct Board {
    private(set) var snapshot = Snapshot(sessions: [], today: DayStats())
    private(set) var focus = 0
    /// The session the user tapped to, held for a minute.
    private var pinnedID: String?
    private var pinnedUntil = Date.distantPast
    /// Permission requests answered here, until the hook has taken the answer.
    private var answered: [String: Answer] = [:]

    var focused: SessionState? { snapshot.sessions.indices.contains(focus) ? snapshot.sessions[focus] : nil }

    /// The files, as just read.
    mutating func load(_ fresh: Snapshot, now: Date) {
        snapshot = fresh
        // Answered here, a request is over for the Touch Bar, though the hook may not have taken the answer yet.
        let held = Set(snapshot.sessions.compactMap { $0.ask?.id })
        answered = answered.filter { held.contains($0.key) }
        for i in snapshot.sessions.indices {
            if let id = snapshot.sessions[i].ask?.id, let answer = answered[id] { snapshot.sessions[i].take(answer) }
        }
        settle(now)
    }

    /// Allow, Deny or ↗ for the request with that id; false when no hook holds it any more.
    mutating func answer(_ id: String, _ answer: Answer, now: Date) -> Bool {
        guard let i = snapshot.sessions.firstIndex(where: { $0.ask?.id == id }), snapshot.sessions[i].ask?.isOpen == true else { return false }
        answered[id] = answer
        snapshot.sessions[i].take(answer)
        // Another session asking for you comes forward at once, so the dashboard stays open for it.
        settle(now)
        return true
    }

    /// The pill: the next session. While Claude asks for you, the next one asking: any other would give way at once.
    mutating func cycle(now: Date) {
        let sessions = snapshot.sessions
        guard !sessions.isEmpty else { return }
        let ring = sessions[0].phase == .waiting ? sessions.indices.filter { sessions[$0].phase == .waiting } : Array(sessions.indices)
        focus = ring.first { $0 > focus } ?? ring[0]
        pinnedID = sessions[focus].id
        pinnedUntil = now.addingTimeInterval(60)
    }

    /// In order again, with the answers given here, and the session in front: the most urgent, unless the user tapped to
    /// another in the last minute and it is not one a request for them would wait behind.
    private mutating func settle(_ now: Date) {
        snapshot.sessions = Store.sorted(snapshot.sessions, now: now)
        if let pinnedID, now < pinnedUntil, let i = snapshot.sessions.firstIndex(where: { $0.id == pinnedID }),
           snapshot.sessions[0].phase != .waiting || snapshot.sessions[i].phase == .waiting {
            focus = i
        } else {
            focus = 0
            pinnedID = nil
        }
    }
}
