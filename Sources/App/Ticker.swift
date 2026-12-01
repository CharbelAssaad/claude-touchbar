import AppKit

/// One line that scrolls, news-ticker style, when it is wider than its room: a pause at the start of each new text,
/// then a steady crawl, looping with a gap. Its edges fade into the Touch Bar's black.
final class TickerView: NSView {
    var text = NSAttributedString() {
        didSet {
            guard text != oldValue else { return }
            offset = 0
            hold = Self.holdSeconds
            needsDisplay = true
        }
    }

    private var offset: CGFloat = 0
    private var hold = TickerView.holdSeconds
    private static let holdSeconds = 1.5
    private static let speed: CGFloat = 30
    private static let gap: CGFloat = 80
    private static let fade: CGFloat = 16

    override init(frame: NSRect) {
        super.init(frame: frame)
        // It takes whatever room the row leaves.
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    private var scrolls: Bool { text.size().width > bounds.width }

    /// Moves the text on by `dt` seconds.
    func advance(_ dt: Double) {
        guard scrolls else {
            if offset != 0 { offset = 0; needsDisplay = true }
            return
        }
        if hold > 0 { hold -= dt; return }
        offset += Self.speed * CGFloat(dt)
        if offset >= text.size().width + Self.gap {
            offset = 0
            hold = Self.holdSeconds
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = text.size()
        let y = (bounds.height - size.height) / 2
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        text.draw(at: NSPoint(x: -offset, y: y))
        if scrolls {
            text.draw(at: NSPoint(x: -offset + size.width + Self.gap, y: y))
            let clear = NSColor.black.withAlphaComponent(0)
            NSGradient(starting: clear, ending: .black)?.draw(in: NSRect(x: bounds.maxX - Self.fade, y: 0, width: Self.fade, height: bounds.height), angle: 0)
            if offset > 0 {
                NSGradient(starting: .black, ending: clear)?.draw(in: NSRect(x: 0, y: 0, width: Self.fade, height: bounds.height), angle: 0)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
