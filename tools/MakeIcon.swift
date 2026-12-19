// Draws the app icon (a blue tile with a white activity line) as a 1024 px PNG.
// Usage: swift tools/MakeIcon.swift <output.png>
import AppKit

let size = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let s = CGFloat(size)
let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
let shape = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
NSGradient(starting: NSColor(red: 0.13, green: 0.55, blue: 0.85, alpha: 1),
           ending: NSColor(red: 0.04, green: 0.30, blue: 0.60, alpha: 1))?
    .draw(in: shape, angle: -90)

NSColor.white.withAlphaComponent(0.18).setStroke()
for i in 1..<5 {
    let y = tile.minY + tile.height * CGFloat(i) / 5
    let line = NSBezierPath()
    line.move(to: NSPoint(x: tile.minX + s * 0.06, y: y))
    line.line(to: NSPoint(x: tile.maxX - s * 0.06, y: y))
    line.lineWidth = s * 0.006
    line.stroke()
}

let points: [CGFloat] = [0.30, 0.34, 0.28, 0.52, 0.44, 0.70, 0.40, 0.48, 0.62, 0.55]
let pulse = NSBezierPath()
for (index, value) in points.enumerated() {
    let x = tile.minX + s * 0.08 + (tile.width - s * 0.16) * CGFloat(index) / CGFloat(points.count - 1)
    let y = tile.minY + tile.height * value
    if index == 0 { pulse.move(to: NSPoint(x: x, y: y)) } else { pulse.line(to: NSPoint(x: x, y: y)) }
}
pulse.lineWidth = s * 0.035
pulse.lineJoinStyle = .round
pulse.lineCapStyle = .round
NSColor.white.setStroke()
pulse.stroke()

NSGraphicsContext.restoreGraphicsState()
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: output))
