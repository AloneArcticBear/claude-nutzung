//claude
// Zeichnet das App-Icon: swift Tools/icon.swift <Ausgabeordner.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

let stops: [(Double, (Double, Double, Double))] = [
    (0.00, (0.19, 0.78, 0.35)), (0.45, (1.00, 0.82, 0.04)), (0.75, (1.00, 0.58, 0.04)), (1.00, (1.00, 0.27, 0.23)),
]

func gradient(_ t: Double) -> NSColor {
    let upper = max(stops.firstIndex { t <= $0.0 } ?? stops.count - 1, 1)
    let (a, b) = (stops[upper - 1], stops[upper])
    let f = (t - a.0) / (b.0 - a.0)
    return color(a.1.0 + (b.1.0 - a.1.0) * f, a.1.1 + (b.1.1 - a.1.1) * f, a.1.2 + (b.1.2 - a.1.2) * f)
}

func draw(_ size: Double) {
    let scale = size / 1024
    func s(_ value: Double) -> Double { value * scale }
    let tile = NSBezierPath(roundedRect: NSRect(x: s(100), y: s(100), width: s(824), height: s(824)), xRadius: s(185), yRadius: s(185))
    NSGradient(starting: color(0.20, 0.21, 0.25), ending: color(0.09, 0.09, 0.12))!.draw(in: tile, angle: -90)

    // Offener Ring von links unten nach rechts unten, zu drei Vierteln gefüllt.
    let center = NSPoint(x: s(512), y: s(490))
    let (from, sweep, radius) = (225.0, 270.0, s(255))
    func arc(_ start: Double, _ end: Double, _ stroke: NSColor, cap: NSBezierPath.LineCapStyle = .butt) {
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: radius, startAngle: from - sweep * start, endAngle: from - sweep * end, clockwise: true)
        path.lineWidth = s(88)
        path.lineCapStyle = cap
        stroke.setStroke()
        path.stroke()
    }
    arc(0, 1, NSColor(white: 1, alpha: 0.13), cap: .round)
    let filled = 0.76, steps = 180
    arc(0, 0.001, gradient(0), cap: .round)
    arc(filled - 0.001, filled, gradient(filled), cap: .round)
    for step in 0..<steps {
        let a = filled * Double(step) / Double(steps), b = filled * Double(step + 1) / Double(steps)
        arc(a, min(b + 0.003, filled), gradient(a))
    }

    // Zeiger
    let angle = (from - sweep * filled) * .pi / 180
    let needle = NSBezierPath()
    needle.move(to: center)
    needle.line(to: NSPoint(x: center.x + cos(angle) * s(150), y: center.y + sin(angle) * s(150)))
    needle.lineWidth = s(40)
    needle.lineCapStyle = .round
    NSColor.white.setStroke()
    needle.stroke()
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - s(46), y: center.y - s(46), width: s(92), height: s(92))).fill()
}

for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let pixels = points * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(Double(pixels))
        NSGraphicsContext.current?.flushGraphics()
        let name = "icon_\(points)x\(points)\(factor == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
