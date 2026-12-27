import AppKit

// Usage: draw <icon.png> [menu-bar-preview.png]   Draws the 1024 px app icon.
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func save(_ width: Int, _ height: Int, _ path: String, _ draw: () -> Void) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

try save(1024, 1024, CommandLine.arguments[1]) {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [color(0x3A2A78), color(0x17112F)])!.draw(in: tile, angle: -90)
    let place = NSAffineTransform()
    place.translateX(by: 232, yBy: 238)
    place.scale(by: 5.6)
    place.concat()
    color(0xF4F0FF).set()
    Logo.band.stroke()
    Logo.play.fill(); Logo.play.stroke()
    NSGradient(colors: [color(0xFFB08A), color(0xFF5E7A)])!.draw(in: Logo.leftCup, angle: -90)
    NSGradient(colors: [color(0x8DEBFF), color(0x3E9BFF)])!.draw(in: Logo.rightCup, angle: -90)
}

if CommandLine.arguments.count > 2 {
    try save(900, 260, CommandLine.arguments[2]) {
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 900, height: 260).fill()
        for (i, image) in [Logo.menuBarIdle, Logo.menuBarPlaying].enumerated() {
            image.draw(in: NSRect(x: 30 + i * 260, y: 30, width: 200, height: 200))
            image.draw(in: NSRect(x: 580 + i * 80, y: 110, width: 36, height: 36))
        }
    }
}
