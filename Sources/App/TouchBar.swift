import AppKit

/// The spark in the Control Strip, and the full-width dashboard it opens:
///
///   ✕  [✳ Editing]  ✏️ worker.ts  💬 Claude's latest words, scrolling…  ⏱ 1:40  🔧 30  ✏️ 2  +●  [↗ my-app]
///
/// and, when a permission request waits for it:
///
///   ✕  [✳ Needs you]  ⚡️ npm test  Claude needs your permission to use Bash · npm test  [Deny] [Allow]  [↗ my-app]
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private static let base = Bundle.main.bundleIdentifier ?? "claude-touchbar"
    static let stripID = NSTouchBarItem.Identifier(base + ".strip")
    static let dashboardID = NSTouchBarItem.Identifier(base + ".dashboard")

    /// Tapping the status pill shows the next session.
    var onCycle: () -> Void = {}
    /// Allow, Deny, or ↗ (left to the terminal) for the permission request with that id.
    var onAnswer: (String, Answer) -> Void = { _, _ in }

    /// Allow and Deny take no tap until they have been on the Touch Bar this long: the bar can open by itself under
    /// fingers on the number row.
    static let armDelay: TimeInterval = 1

    private let stripItem = NSCustomTouchBarItem(identifier: TouchBarController.stripID)
    private let stripButton = NSButton(title: "", target: nil, action: nil)
    private lazy var bar: NSTouchBar = {
        let b = NSTouchBar()
        b.delegate = self
        b.defaultItemIdentifiers = [Self.dashboardID]
        return b
    }()

    private let close = NSButton(title: "✕", target: nil, action: nil)
    private let pill = NSButton(title: "", target: nil, action: nil)
    private let detail = TouchBarController.label(size: 14, color: .white)
    private let ticker = TickerView(frame: .zero)
    private let stats = TouchBarController.label(size: 12, color: Look.dim, mono: true)
    private let others = TouchBarController.label(size: 13, color: .white)
    private let deny = NSButton(title: "Deny", target: nil, action: nil)
    private let allow = NSButton(title: "Allow", target: nil, action: nil)
    private let jump = NSButton(title: "↗", target: nil, action: nil)
    private lazy var row: NSStackView = {
        let stack = NSStackView(views: [close, pill, detail, ticker, stats, others, deny, allow, jump])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 12
        return stack
    }()

    /// Where ↗ goes: the app hosting the focused session, and its terminal.
    private var jumpTarget: (app: String, tty: String?)?
    /// The latest face, for a dashboard opened between frames.
    private var last: (face: Face, t: Double)?
    private var autoPresented = false
    private var lastPhase: Phase?
    /// The permission request on show, and from when Allow and Deny take a tap.
    private var askID: String?
    private var armedAt = Date.distantFuture

    /// Whether the dashboard is on the Touch Bar (so its ticker needs frames).
    var isOpen: Bool { bar.isVisible }

    func install() {
        stripButton.target = self
        stripButton.action = #selector(toggle)
        // The Control Strip caps its items' width, so the spark goes alone; the clock is on the dashboard.
        stripButton.imagePosition = .imageOnly
        stripItem.view = stripButton

        close.target = self
        close.action = #selector(fold)
        close.bezelColor = Look.slate
        close.widthAnchor.constraint(equalToConstant: 36).isActive = true
        pill.target = self
        pill.action = #selector(cycle)
        pill.font = .systemFont(ofSize: 13, weight: .semibold)
        pill.imagePosition = .imageLeading
        pill.imageHugsTitle = true
        // Fixed, or the row jumps as the verb changes.
        pill.widthAnchor.constraint(equalToConstant: 150).isActive = true
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: 210).isActive = true
        ticker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        for (button, color, selector) in [(deny, Look.red, #selector(denyTapped)), (allow, Look.green, #selector(allowTapped))] {
            button.target = self
            button.action = selector
            button.bezelColor = color
            button.font = .systemFont(ofSize: 13, weight: .semibold)
            button.widthAnchor.constraint(equalToConstant: 76).isActive = true
            button.isHidden = true
        }
        jump.target = self
        jump.action = #selector(jumpToSession)
        jump.font = .systemFont(ofSize: 13, weight: .medium)
        jump.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true
        for view in [close, pill, detail, stats, others, deny, allow, jump] { view.setContentHuggingPriority(.init(750), for: .horizontal) }
        row.widthAnchor.constraint(equalToConstant: Settings.rowWidth).isActive = true

        DFR.showCloseBox(true)
        NSTouchBarItem.addSystemTrayItem(stripItem)
        DFR.setPresence(Self.stripID, true)
    }

    func uninstall() {
        NSTouchBar.dismissSystemModalTouchBar(bar)
        DFR.setPresence(Self.stripID, false)
        NSTouchBarItem.removeSystemTrayItem(stripItem)
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == Self.dashboardID else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = row
        return item
    }

    func show() {
        // Placement 1 gives the dashboard the whole width; 0 would keep the Control Strip beside it and clip the row.
        // Without the Control Strip, our ✕ (or the end of the wait) folds it back.
        NSTouchBar.presentSystemModalTouchBar(bar, placement: 1, systemTrayItemIdentifier: Self.stripID)
        // Folded, it is not kept up to date: bring it up to date now.
        if let last { fill(last.face, t: last.t) }
    }

    @objc func fold() {
        NSTouchBar.minimizeSystemModalTouchBar(bar)
        autoPresented = false
        // Opened again, Allow and Deny wait out their delay again.
        askID = nil
        // Folding takes our item out of the Control Strip: put it back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { DFR.setPresence(Self.stripID, true) }
    }

    @objc private func toggle() {
        bar.isVisible ? fold() : show()
    }

    @objc private func cycle() { onCycle() }

    @objc private func allowTapped() { answer(.allow) }
    @objc private func denyTapped() { answer(.deny) }

    private func answer(_ answer: Answer) {
        guard let askID, Date() >= armedAt else { return }
        onAnswer(askID, answer)
    }

    @objc private func jumpToSession() {
        // Going to the terminal leaves the request to Claude Code's own prompt there.
        if let askID { onAnswer(askID, .pass) }
        guard let jumpTarget else { return }
        Jump.to(app: jumpTarget.app, tty: jumpTarget.tty)
        fold()
    }

    /// Moves the ticker on by `dt` seconds.
    func advance(_ dt: Double) {
        if bar.isVisible { ticker.advance(dt) }
    }

    /// Puts `face` on the Touch Bar. When Claude starts waiting on you, the dashboard opens by itself (unless turned
    /// off), and folds away again once it no longer is.
    func render(_ face: Face, t: Double, focused: SessionState?, autoExpand: Bool) {
        stripButton.image = Spark.image(face.mood, t: t, size: 24, color: Spark.color(face.mood))
        stripButton.bezelColor = face.stripColor
        last = (face, t)
        jumpTarget = focused?.hostApp.map { ($0, focused?.tty) }
        // The dashboard is drawn only while it is on the Touch Bar.
        if bar.isVisible { fill(face, t: t) }

        let phase = focused?.phase
        if autoExpand, phase == .waiting, lastPhase != .waiting, !bar.isVisible {
            show()
            autoPresented = true
        } else if autoPresented, phase != .waiting {
            fold()
        }
        lastPhase = phase
    }

    private func fill(_ face: Face, t: Double) {
        pill.image = Spark.image(face.mood, t: t, size: 20, color: face.pillSparkColor)
        pill.title = face.pill
        pill.bezelColor = face.pillColor
        detail.stringValue = face.detail
        detail.textColor = face.detailColor
        detail.isHidden = face.detail.isEmpty
        ticker.text = face.ticker
        // A request to answer takes the place of the numbers and the other sessions.
        if face.askID != askID {
            askID = face.askID
            armedAt = Date().addingTimeInterval(Self.armDelay)
        }
        let asking = askID != nil
        let armed = asking && Date() >= armedAt
        for button in [deny, allow] {
            button.isHidden = !asking
            button.isEnabled = armed
        }
        stats.stringValue = face.stats
        stats.isHidden = face.stats.isEmpty || asking
        others.attributedStringValue = face.others
        others.isHidden = face.others.length == 0 || asking
        jump.title = face.project.isEmpty ? "↗" : "↗ \(face.project)"
        jump.isHidden = face.project.isEmpty && !face.canJump
        jump.isEnabled = face.canJump
        jump.bezelColor = face.jumpColor
    }

    private static func label(size: CGFloat, color: NSColor, mono: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = mono ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        l.textColor = color
        l.lineBreakMode = .byTruncatingTail
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return l
    }
}
