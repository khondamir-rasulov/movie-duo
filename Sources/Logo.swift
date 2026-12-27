import AppKit

/// One headband, two ear cups, a play button: two people sharing one movie.
/// Drawn in a 100 × 100 space so the menu bar and the app icon share one shape.
enum Logo {
    static let band: NSBezierPath = {
        let path = NSBezierPath()
        path.lineWidth = 9
        path.lineCapStyle = .round
        path.move(to: NSPoint(x: 14, y: 36))
        path.line(to: NSPoint(x: 14, y: 50))
        path.appendArc(withCenter: NSPoint(x: 50, y: 50), radius: 36, startAngle: 180, endAngle: 0, clockwise: true)
        path.line(to: NSPoint(x: 86, y: 36))
        return path
    }()
    static let leftCup = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 20, height: 36), xRadius: 9, yRadius: 9)
    static let rightCup = NSBezierPath(roundedRect: NSRect(x: 71, y: 9, width: 20, height: 36), xRadius: 9, yRadius: 9)
    static let play: NSBezierPath = {
        let path = NSBezierPath()
        path.lineWidth = 6
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: 43, y: 56))
        path.line(to: NSPoint(x: 43, y: 32))
        path.line(to: NSPoint(x: 62, y: 44))
        path.close()
        return path
    }()

    static let menuBarIdle = menuBar(opacity: 0.55)
    static let menuBarPlaying = menuBar(opacity: 1)

    /// Fades the play button until sound is going to both.
    private static func menuBar(opacity: CGFloat) -> NSImage {
        let side = 18.0
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let scale = NSAffineTransform()
            scale.scale(by: side / 100)
            scale.concat()
            NSColor.black.set()
            band.stroke(); leftCup.fill(); rightCup.fill()
            NSColor.black.withAlphaComponent(opacity).set()
            play.fill()
            if opacity == 1 { play.stroke() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Movie Duo"
        return image
    }
}
