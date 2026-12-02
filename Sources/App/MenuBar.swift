import AppKit

/// The same status in the menu bar, for when the Touch Bar is busy, and the way to quit.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    var onShowTouchBar: () -> Void = {}
    var snapshot: () -> Snapshot = { Snapshot(sessions: [], today: DayStats()) }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()

    func install() {
        menu.delegate = self
        item.menu = menu
        item.button?.image = Spark.image(.idle, t: 0, size: 16, color: Spark.color(.idle))
    }

    private var shown = ""

    /// A still spark in the state's colour, set only when the state or the clock changes: each new image makes the
    /// menu bar lay itself out again, too costly at the Touch Bar's frame rate.
    func render(_ face: Face) {
        let key = "\(face.mood.name)|\(face.strip.string)"
        guard key != shown else { return }
        shown = key
        item.button?.image = Spark.image(face.mood, t: 0, size: 16, color: Spark.color(face.mood))
        item.button?.imagePosition = face.strip.length == 0 ? .imageOnly : .imageLeading
        let title = NSMutableAttributedString(string: face.strip.length == 0 ? "" : " ")
        title.append(face.strip)
        item.button?.attributedTitle = title
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let snap = snapshot()
        let now = Date()
        if snap.sessions.isEmpty { menu.addItem(disabled("No Claude Code session")) }
        for s in snap.sessions {
            let line = NSMutableAttributedString(string: "● ", attributes: [.foregroundColor: Look.color(s.phase)])
            line.append(NSAttributedString(string: "\(s.project)  —  \(describe(s, now: now))"))
            let entry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            entry.attributedTitle = line
            entry.isEnabled = false
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let t = snap.today
        menu.addItem(disabled(t.turns == 0 ? "Today: nothing yet" : "Today: \(t.turns) turns · \(Look.duration(t.seconds)) · \(t.tools) tools · \(t.edits) files"))
        menu.addItem(.separator())
        menu.addItem(action("Show on Touch Bar", #selector(showTouchBar)))
        let auto = action("Open the Touch Bar when Claude needs you", #selector(toggleAutoExpand))
        auto.state = Settings.autoExpand ? .on : .off
        menu.addItem(auto)
        let answer = action("Allow or Deny on the Touch Bar", #selector(toggleAnswerPermissions))
        answer.state = Settings.answerPermissions ? .on : .off
        menu.addItem(answer)
        menu.addItem(.separator())
        menu.addItem(action("Quit Claude Touch Bar", #selector(quit), key: "q"))
    }

    private func describe(_ s: SessionState, now: Date) -> String {
        let elapsed = s.turnStartedAt.map { Look.clock(now.timeIntervalSince($0)) } ?? ""
        switch s.phase {
        case .waiting: return s.message ?? "needs you"
        case .tool: return "\(Look.verb(s.tool)) \(s.detail ?? "") · \(elapsed)"
        case .thinking: return "thinking · \(elapsed)"
        case .compacting: return "compacting"
        case .done: return "done in \(Look.duration(s.lastTurnSeconds ?? 0))"
        case .idle: return "idle"
        }
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        entry.target = self
        return entry
    }

    @objc private func showTouchBar() { onShowTouchBar() }
    @objc private func toggleAutoExpand() { Settings.autoExpand.toggle() }
    @objc private func toggleAnswerPermissions() { Settings.answerPermissions.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// The app's settings, in its `defaults` domain (its bundle identifier), e.g.
/// `defaults write io.github.claude-touchbar autoExpand -bool false`. rowWidth is read at launch, the rest live.
/// Read with `bool(forKey:)` and `double(forKey:)`, so a value written without a type (`… rowWidth 1060`) or given on
/// the command line (`-answerPermissions YES`, as the demo does) counts too.
enum Settings {
    private static let store = UserDefaults.standard

    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        store.object(forKey: key) == nil ? fallback : store.bool(forKey: key)
    }

    private static func number(_ key: String, _ fallback: Double) -> Double {
        store.object(forKey: key) == nil ? fallback : store.double(forKey: key)
    }

    /// The dashboard opens by itself when Claude needs you (also a menu bar switch).
    static var autoExpand: Bool {
        get { flag("autoExpand", true) }
        set { store.set(newValue, forKey: "autoExpand") }
    }

    /// The dashboard's width in points: 988 fits the Touch Bar of a MacBook Pro with a physical Esc key (2008
    /// pixels); the earlier ones with a virtual Esc have room for about 1060.
    static var rowWidth: CGFloat {
        CGFloat(number("rowWidth", 988))
    }

    /// Allow and Deny on the Touch Bar for Claude's permission requests (also a menu bar switch). Off, the hook never
    /// waits.
    static var answerPermissions: Bool {
        get { flag("answerPermissions", false) }
        set { store.set(newValue, forKey: "answerPermissions") }
    }

    /// For how long, in seconds, Allow and Deny stay on offer (at most 590). Claude Code's own prompt is up in the
    /// terminal all along, and whichever answers first wins.
    static var answerWait: Double {
        number("answerWait", 300)
    }

    /// A turn at least this long, in seconds, ends with confetti; 0 turns it off.
    static var confettiAfter: Double {
        number("confettiAfter", 120)
    }
}
