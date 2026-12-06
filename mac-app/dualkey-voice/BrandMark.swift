import AppKit

enum BrandMark {
    static let blue = NSColor(srgbRed: 0.18, green: 0.36, blue: 0.82, alpha: 1)

    enum Activity: Equatable {
        case idle, recording, recognizing, typing
        var label: String? {
            switch self {
            case .idle: nil
            case .recording: "正在录音"
            case .recognizing: "正在识别"
            case .typing: "正在打字"
            }
        }
    }

    static func artwork(in rect: NSRect, monochrome: Bool = false, activity: Activity = .idle) {
        let unit = min(rect.width, rect.height)
        let origin = NSPoint(x: rect.midX - unit / 2, y: rect.midY - unit / 2)
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: origin.x + x * unit, y: origin.y + y * unit)
        }
        func line(from x: CGFloat, _ y: CGFloat, to end: NSPoint, width: CGFloat, color: NSColor) {
            let path = NSBezierPath()
            path.lineWidth = width * unit
            path.lineCapStyle = .round
            path.move(to: point(x, y)); path.line(to: end)
            color.setStroke(); path.stroke()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, diameter: CGFloat, color: NSColor) {
            let p = point(x - diameter / 2, y - diameter / 2)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(origin: p, size: .init(width: diameter * unit, height: diameter * unit))).fill()
        }

        let inset = (monochrome ? 0.075 : 0.095) * unit
        let tile = NSRect(origin: origin, size: NSSize(width: unit, height: unit)).insetBy(dx: inset, dy: inset)
        let corner = (monochrome ? 0.19 : 0.195) * unit
        let keycap = NSBezierPath(roundedRect: tile, xRadius: corner, yRadius: corner)
        if monochrome {
            NSColor.black.setStroke()
            keycap.lineWidth = 0.078 * unit
            keycap.stroke()
        } else {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(srgbRed: 0.07, green: 0.14, blue: 0.32, alpha: 0.32)
            shadow.shadowBlurRadius = unit * 0.052
            shadow.shadowOffset = NSSize(width: 0, height: -unit * 0.028)
            shadow.set()
            blue.setFill(); keycap.fill()
            NSGraphicsContext.restoreGraphicsState()
            let teal = NSColor(srgbRed: 0.12, green: 0.67, blue: 0.65, alpha: 1)
            let ink = NSColor(srgbRed: 0.16, green: 0.29, blue: 0.73, alpha: 1)
            NSGradient(starting: ink, ending: teal)?.draw(in: keycap, angle: 42)
            NSColor.white.withAlphaComponent(0.28).setStroke()
            keycap.lineWidth = unit * 0.012; keycap.stroke()
        }

        let glyph = monochrome ? NSColor.black : .white
        if !monochrome {
            let face = NSRect(origin: point(0.19, 0.25), size: .init(width: 0.285 * unit, height: 0.50 * unit))
            let other = face.offsetBy(dx: unit * 0.335, dy: 0)
            for frame in [face, other] {
                let key = NSBezierPath(roundedRect: frame, xRadius: unit * 0.075, yRadius: unit * 0.075)
                glyph.withAlphaComponent(0.13).setFill(); key.fill()
                glyph.withAlphaComponent(0.25).setStroke(); key.lineWidth = unit * 0.012; key.stroke()
            }
        }
        line(from: 0.50, 0.30, to: point(0.50, 0.70), width: monochrome ? 0.050 : 0.016,
             color: glyph.withAlphaComponent(monochrome ? 0.72 : 0.30))
        let baseline: CGFloat = 0.51
        let bars: [(CGFloat, CGFloat)] = [(0.245, 0.12), (0.33, 0.31), (0.415, 0.19)]
        for (x, height) in bars {
            line(from: x, baseline - height / 2, to: point(x, baseline + height / 2),
                 width: 0.056, color: glyph)
        }
        switch activity {
        case .idle:
            line(from: 0.60, 0.51, to: point(0.73, 0.51), width: 0.052, color: glyph)
        case .recording:
            dot(0.665, 0.51, diameter: 0.18, color: glyph)
        case .recognizing:
            for x in [0.58, 0.665, 0.75] { dot(x, 0.51, diameter: 0.06, color: glyph) }
        case .typing:
            for y in [0.435, 0.585] { line(from: 0.60, y, to: point(0.73, y), width: 0.052, color: glyph) }
        }
    }

    static func image(size: CGFloat, monochrome: Bool = false, activity: Activity = .idle) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            artwork(in: rect, monochrome: monochrome, activity: activity)
            return true
        }
        image.isTemplate = monochrome
        return image
    }
}
