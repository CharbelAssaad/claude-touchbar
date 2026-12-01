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
    /// Claude's latest words in the focused session.
    private var reply: Reply?

    func applicationDidFinishLaunching(_ notification: Notification) {
        touchBar.onCycle = { [weak self] in self?.cycle() }
        menuBar.onShowTouchBar = { [weak self] in self?.touchBar.show() }
        menuBar.snapshot = { [weak self] in self?.snapshot ?? Snapshot(sessions: [], today: DayStats()) }
        touchBar.install()
        menuBar.install()
        reload()
        // CTB_PRESENT=1 keeps the dashboard open from the start (the demo and its screenshots).
        if ProcessInfo.processInfo.environment["CTB_PRESENT"] == "1" { touchBar.show() }
        // 24 frames a second drive the spark; the files are read every twelfth.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        touchBar.uninstall()
    }

    private func tick() {
        frame += 1
        let now = Date()
        touchBar.advance(now.timeIntervalSince(lastTick))
        lastTick = now
        let refresh = frame % 12 == 0
        if refresh { reload() }
        // A still spark is drawn only when the files are read, to spare the battery.
        if refresh || moving { render() }
    }

    private func reload() {
        snapshot = Store.load()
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
        menuBar.render(face, t: t)
    }
}

// Top-level code runs on the main thread.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
