import AppKit

/// The "Stack & Tunnel" glyph for the menu bar (same shape as the app icon, simplified).
///
/// It's a *template image*: drawn in black with transparency only, and macOS
/// recolours it for light/dark menu bars and for the highlighted (clicked) state.
/// That's why the states use shapes (a dot, a slash, dimming) rather than colours.
/// Coordinates match the 18×18 SVG on the design canvas (y grows downward).
@MainActor
enum MenuBarIcon {
    enum State {
        case normal      // everything fine
        case attention   // warning or critical alerts: dot badge
        case offline     // can't reach the Pi: dimmed and slashed
    }

    private static var cache: [State: NSImage] = [:]

    static func image(_ state: State) -> NSImage {
        if let cached = cache[state] { return cached }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = switch state {
        case .normal: "Lab Monitor"
        case .attention: "Lab Monitor, needs attention"
        case .offline: "Lab Monitor, can't reach the Pi"
        }
        cache[state] = image
        return image
    }

    private static func draw(_ state: State) {
        let ink = NSColor.black.withAlphaComponent(state == .offline ? 0.45 : 1)
        ink.set()

        // Tunnel: two legs joined by a half circle over the top.
        let arch = NSBezierPath()
        arch.move(to: NSPoint(x: 2.8, y: 16.2))
        arch.line(to: NSPoint(x: 2.8, y: 8.6))
        arch.appendArc(withCenter: NSPoint(x: 9, y: 8.6), radius: 6.2, startAngle: 180, endAngle: 360, clockwise: false)
        arch.line(to: NSPoint(x: 15.2, y: 16.2))
        arch.lineWidth = 1.5
        arch.lineCapStyle = .round
        arch.lineJoinStyle = .round
        arch.stroke()

        // Container stack
        for y in [7.8, 10.8, 13.8] {
            NSBezierPath(roundedRect: NSRect(x: 5.9, y: y, width: 6.2, height: 2.1), xRadius: 0.7, yRadius: 0.7).fill()
        }

        switch state {
        case .normal:
            break
        case .attention:
            // Punch a ring out of the arch so the dot reads clearly, then draw the dot.
            knockout { NSBezierPath(ovalIn: circle(x: 15.4, y: 2.8, r: 3.3)).fill() }
            NSColor.black.set()
            NSBezierPath(ovalIn: circle(x: 15.4, y: 2.8, r: 2.6)).fill()
        case .offline:
            let slash = NSBezierPath()
            slash.move(to: NSPoint(x: 2.5, y: 15.5))
            slash.line(to: NSPoint(x: 15.5, y: 2.5))
            slash.lineCapStyle = .round
            knockout { slash.lineWidth = 3.4; slash.stroke() }
            NSColor.black.set()
            slash.lineWidth = 1.5
            slash.stroke()
        }
    }

    /// Draws with the "clear" blend mode: erases pixels instead of painting them.
    private static func knockout(_ body: () -> Void) {
        let ctx = NSGraphicsContext.current
        let previous = ctx?.compositingOperation ?? .sourceOver
        ctx?.compositingOperation = .clear
        body()
        ctx?.compositingOperation = previous
    }

    private static func circle(x: CGFloat, y: CGFloat, r: CGFloat) -> NSRect {
        NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
    }
}
