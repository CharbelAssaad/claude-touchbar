import AppKit

/// Claude's spark, the orange starburst, drawn fresh for each frame: it shimmers while Claude works, pulses when it
/// needs you, squeezes while compacting, bursts when a turn ends and rests otherwise.
enum Spark {
    enum Mood: Equatable {
        case working
        case waiting
        case compacting
        /// `age`: seconds since the turn ended, for the burst.
        case done(age: Double)
        case idle

        var name: String {
            switch self {
            case .working: "working"
            case .waiting: "waiting"
            case .compacting: "compacting"
            case .done: "done"
            case .idle: "idle"
            }
        }

        /// Whether it moves, so the app can draw fewer frames when nothing does.
        var animates: Bool {
            switch self {
            case .working, .waiting, .compacting: true
            case let .done(age): age < 2
            case .idle: false
            }
        }
    }

    /// The rays, irregular as in the logo: a length (of the radius) and a nudge off the even spacing, in degrees.
    private static let rays: [(length: CGFloat, nudge: CGFloat)] = [
        (1.00, 0), (0.70, 4), (0.90, -3), (0.64, 5), (0.96, -2), (0.72, 3),
        (0.86, -4), (0.62, 2), (0.98, -5), (0.74, 3), (0.84, -2), (0.68, 4),
    ]

    /// The spark for `mood` at animation time `t` (seconds), `size` points square, in `color`.
    static func image(_ mood: Mood, t: Double, size: CGFloat, color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(mood, t: t, in: rect, color: color)
            return true
        }
        image.isTemplate = false
        return image
    }

    static func color(_ mood: Mood) -> NSColor {
        switch mood {
        case .working: Look.coral
        case .waiting: Look.amber
        case .compacting: Look.violet
        case .done: Look.green
        case .idle: Look.coral.withAlphaComponent(0.55)
        }
    }

    private static func draw(_ mood: Mood, t: Double, in rect: NSRect, color: NSColor) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 * 0.92
        var rotation = 0.0
        var scale: (Int) -> CGFloat = { _ in 1 }
        switch mood {
        case .working:
            // A slow turn, and a wave running round the rays.
            rotation = t * 0.55
            scale = { i in 0.72 + 0.28 * CGFloat((sin(t * 4.2 - Double(i) * 0.95) + 1) / 2) }
        case .waiting:
            // Every ray together, quick: look here.
            let beat = CGFloat((sin(t * 6.5) + 1) / 2)
            scale = { _ in 0.70 + 0.30 * beat }
        case .compacting:
            // Squeezed in and let out, slowly.
            let squeeze = CGFloat((sin(t * 2.4) + 1) / 2)
            rotation = -t * 0.3
            scale = { _ in 0.45 + 0.55 * squeeze }
        case let .done(age):
            // A burst past full length that settles.
            let burst = CGFloat(exp(-age * 3) * sin(age * 13))
            scale = { _ in 1 + 0.35 * burst }
        case .idle:
            break
        }
        color.setStroke()
        for (i, ray) in rays.enumerated() {
            let angle = Double(i) / Double(rays.count) * 2 * .pi + Double(ray.nudge) * .pi / 180 + rotation
            let length = radius * ray.length * min(scale(i), 1.25)
            let path = NSBezierPath()
            path.lineWidth = radius * 0.19
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: center.x + cos(angle) * radius * 0.12, y: center.y + sin(angle) * radius * 0.12))
            path.line(to: NSPoint(x: center.x + cos(angle) * (length - path.lineWidth / 2), y: center.y + sin(angle) * (length - path.lineWidth / 2)))
            path.stroke()
        }
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - radius * 0.2, y: center.y - radius * 0.2, width: radius * 0.4, height: radius * 0.4)).fill()
    }
}
