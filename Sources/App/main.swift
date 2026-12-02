import AppKit

/// Reads the session files the hook writes and keeps the Touch Bar and the menu bar in step, a few times a second.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let touchBar = TouchBarController()
    private let menuBar = MenuBarController()
    private var snapshot = Snapshot(sessions: [], today: DayStats())
    private var focus = 0
    /// The session the user tapped to, held for a minute.
    private var pinnedID: String?
    private var pinnedUntil = Date.distantPast
    private var frame = 0
    private var timer: Timer?
    private let start = Date()
    private var moving = true
    private var lastTick = Date()
    private let transcripts = TranscriptReader()
    /// SIGTERM (`pkill`, `launchctl bootout`), handled as a Quit: app.json goes, and the exit is a clean one.
    private var terminate: DispatchSourceSignal?
    /// Claude's latest words in the focused session.
    private var reply: Reply?
    /// What the hook last read of us (`Paths.app`).
    private var presence: AppPresence?
    /// Permission requests answered here, until the hook has taken the answer.
    private var answered: [String: Answer] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        touchBar.onCycle = { [weak self] in self?.cycle() }
        touchBar.onAnswer = { [weak self] id, answer in self?.answer(id, answer) }
        menuBar.onShowTouchBar = { [weak self] in self?.touchBar.show() }
        menuBar.snapshot = { [weak self] in self?.snapshot ?? Snapshot(sessions: [], today: DayStats()) }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminate = source
        touchBar.install()
        menuBar.install()
        reload()
        // CTB_PRESENT=1 keeps the dashboard open from the start (the demo and its screenshots).
        if ProcessInfo.processInfo.environment["CTB_PRESENT"] == "1" { touchBar.show() }
        // 15 frames a second drive the spark; the files are read every eighth.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Gone, the hook holds no request for us.
        if Coding.read(AppPresence.self, from: Paths.app)?.pid == getpid() { try? FileManager.default.removeItem(at: Paths.app) }
        touchBar.uninstall()
    }

    private func tick() {
        frame += 1
        let now = Date()
        touchBar.advance(now.timeIntervalSince(lastTick))
        lastTick = now
        let refresh = frame % 8 == 0
        if refresh { reload() }
        // A still spark is drawn only when the files are read, to spare the battery.
        if refresh || moving { render() }
    }

    private func reload() {
        announce()
        snapshot = Store.load()
        // Answered here, a request is over for the Touch Bar, though the hook may not have taken the answer yet.
        let held = Set(snapshot.sessions.compactMap { $0.ask?.id })
        answered = answered.filter { held.contains($0.key) }
        for i in snapshot.sessions.indices {
            if let id = snapshot.sessions[i].ask?.id, let answer = answered[id] { applyLocally(answer, to: i) }
        }
        // The most urgent session, unless the user tapped to another in the last minute and none is asking for them.
        if let pinnedID, Date() < pinnedUntil, let i = snapshot.sessions.firstIndex(where: { $0.id == pinnedID }), snapshot.sessions.first?.phase != .waiting || i == 0 {
            focus = i
        } else {
            focus = 0
            pinnedID = nil
        }
        readReply()
    }

    private func readReply() {
        let focused = snapshot.sessions.indices.contains(focus) ? snapshot.sessions[focus] : nil
        reply = focused?.transcript.flatMap { transcripts.latest($0) }
    }

    /// Tells the hook, through `Paths.app`, that we run and whether it should hold permission requests for us.
    private func announce() {
        let now = AppPresence(pid: getpid(), answers: Settings.answerPermissions, wait: Settings.answerWait)
        guard now != presence else { return }
        try? FileManager.default.createDirectory(at: Paths.root, withIntermediateDirectories: true)
        Coding.write(now, to: Paths.app)
        presence = now
    }

    /// Allow, Deny or ↗ on the Touch Bar: the hook holding the request reads it from its answer file.
    private func answer(_ id: String, _ answer: Answer) {
        guard let i = snapshot.sessions.firstIndex(where: { $0.ask?.id == id }), snapshot.sessions[i].ask?.isOpen == true else { return }
        try? FileManager.default.createDirectory(at: Paths.answers, withIntermediateDirectories: true)
        try? Data(answer.rawValue.utf8).write(to: Paths.answer(id), options: .atomic)
        answered[id] = answer
        applyLocally(answer, to: i)
        render()
    }

    /// The session as it will be once the hook has the answer, so the Touch Bar does not wait for it.
    private func applyLocally(_ answer: Answer, to i: Int) {
        snapshot.sessions[i].ask = nil
        switch answer {
        case .allow: snapshot.sessions[i].phase = .tool
        case .deny: snapshot.sessions[i].phase = .thinking
        case .pass: break
        }
    }

    private func cycle() {
        guard !snapshot.sessions.isEmpty else { return }
        focus = (focus + 1) % snapshot.sessions.count
        pinnedID = snapshot.sessions[focus].id
        pinnedUntil = Date().addingTimeInterval(60)
        readReply()
        render()
    }

    private func render() {
        let t = Date().timeIntervalSince(start)
        let face = Face.make(snapshot, focus: focus, t: t, now: Date(), reply: reply)
        moving = face.mood.animates
        let focused = snapshot.sessions.indices.contains(focus) ? snapshot.sessions[focus] : nil
        touchBar.render(face, t: t, focused: focused, autoExpand: Settings.autoExpand)
        menuBar.render(face)
    }
}

// What the app writes (app.json, answers) is for this user alone, as the hook's files are.
umask(0o077)
// Top-level code runs on the main thread.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
