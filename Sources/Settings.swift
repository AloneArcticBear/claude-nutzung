//claude
import AppKit
import SwiftUI

enum MenuSymbol: String, CaseIterable, Identifiable {
    case gauge, ring, bar, sparkles, bolt, flame, brain, hourglass, chart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gauge: return "Tacho"
        case .ring: return "Ring (zeigt den Verbrauch)"
        case .bar: return "Balken (zeigt den Verbrauch)"
        case .sparkles: return "Funken"
        case .bolt: return "Blitz"
        case .flame: return "Flamme"
        case .brain: return "Gehirn"
        case .hourglass: return "Sanduhr"
        case .chart: return "Diagramm"
        }
    }

    private var systemName: String? {
        switch self {
        case .gauge: return "gauge.with.needle"
        case .ring, .bar: return nil
        case .sparkles: return "sparkles"
        case .bolt: return "bolt.fill"
        case .flame: return "flame.fill"
        case .brain: return "brain"
        case .hourglass: return "hourglass"
        case .chart: return "chart.bar.fill"
        }
    }

    /// Ohne Farbe entsteht ein Template-Bild, das sich an helle und dunkle Menüleisten anpasst.
    func image(percent: Double, tint: NSColor?) -> NSImage {
        let color = tint ?? .black
        let image: NSImage
        if let systemName {
            let base = NSImage(systemSymbolName: systemName, accessibilityDescription: "Claude-Nutzung") ?? NSImage()
            var config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            if let tint { config = config.applying(.init(paletteColors: [tint])) }
            image = base.withSymbolConfiguration(config) ?? base
        } else {
            let fraction = min(max(percent / 100, 0), 1)
            image = self == .ring ? Self.ring(fraction, color) : Self.bar(fraction, color)
            image.accessibilityDescription = "Claude-Nutzung"
        }
        image.isTemplate = tint == nil
        return image
    }

    private static func ring(_ fraction: Double, _ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            func arc(to end: CGFloat, _ stroke: NSColor) {
                let path = NSBezierPath()
                path.appendArc(withCenter: center, radius: 6, startAngle: 90, endAngle: end, clockwise: true)
                path.lineWidth = 3
                stroke.setStroke()
                path.stroke()
            }
            arc(to: -269.99, color.withAlphaComponent(0.3))
            if fraction > 0 { arc(to: 90 - 359.99 * fraction, color) }
            return true
        }
    }

    private static func bar(_ fraction: Double, _ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 24, height: 16), flipped: false) { _ in
            let track = NSRect(x: 1, y: 5, width: 22, height: 6)
            let shape = NSBezierPath(roundedRect: track, xRadius: 3, yRadius: 3)
            color.withAlphaComponent(0.3).setFill()
            shape.fill()
            shape.addClip()
            color.setFill()
            NSRect(x: track.minX, y: track.minY, width: track.width * fraction, height: track.height).fill()
            return true
        }
    }
}

enum ColorMode: String, CaseIterable, Identifiable {
    case traffic, claude, blue, violet, green, mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .traffic: return "Verlauf nach Verbrauch"
        case .claude: return "Orange"
        case .blue: return "Blau"
        case .violet: return "Violett"
        case .green: return "Grün"
        case .mono: return "Schwarz-Weiß"
        }
    }

    /// Grundfarbe, auch für die Diagramme.
    var base: NSColor {
        switch self {
        case .traffic, .blue: return .systemBlue
        case .claude: return NSColor(srgbRed: 0.85, green: 0.42, blue: 0.27, alpha: 1)
        case .violet: return .systemPurple
        case .green: return NSColor(srgbRed: 0.13, green: 0.58, blue: 0.30, alpha: 1)
        case .mono: return .labelColor
        }
    }

    /// "forText" nimmt auf hellem Grund dunklere Töne, denn helles Gelb wäre dort nicht lesbar.
    func color(percent: Double, forText: Bool = false) -> NSColor {
        self == .traffic ? UsageGradient.color(percent, forText: forText) : base
    }
}

/// Fließender Verlauf Grün, Gelb, Orange, Rot nach Verbrauch.
enum UsageGradient {
    private typealias RGB = (Double, Double, Double)
    private static let positions = [25.0, 50, 75, 95]
    private static let vivid: [RGB] = [(0.19, 0.78, 0.35), (1.00, 0.82, 0.04), (1.00, 0.58, 0.04), (1.00, 0.27, 0.23)]
    private static let darkInk: [RGB] = [(0.10, 0.54, 0.22), (0.62, 0.49, 0.00), (0.80, 0.40, 0.00), (0.84, 0.00, 0.08)]

    static func color(_ percent: Double, forText: Bool = false) -> NSColor {
        let bright = mix(vivid, percent)
        guard forText else { return bright }
        let ink = mix(darkInk, percent)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? bright : ink }
    }

    /// Verlauf über die ganze Skala von 0 bis 100 %.
    static var stops: [Gradient.Stop] {
        zip(positions, vivid).map { position, rgb in
            Gradient.Stop(color: Color(.sRGB, red: rgb.0, green: rgb.1, blue: rgb.2), location: position / 100)
        }
    }

    private static func mix(_ colors: [RGB], _ percent: Double) -> NSColor {
        let value = min(max(percent, positions[0]), positions[positions.count - 1])
        let upper = max(positions.firstIndex { value <= $0 } ?? positions.count - 1, 1)
        let (from, to) = (colors[upper - 1], colors[upper])
        let t = (value - positions[upper - 1]) / (positions[upper] - positions[upper - 1])
        return NSColor(srgbRed: from.0 + (to.0 - from.0) * t, green: from.1 + (to.1 - from.1) * t,
                       blue: from.2 + (to.2 - from.2) * t, alpha: 1)
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String { ["system": "System", "light": "Hell", "dark": "Dunkel"][rawValue]! }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum MenuContent: String, CaseIterable, Identifiable {
    case both, symbol, percent

    var id: String { rawValue }
    var title: String { ["both": "Beides", "symbol": "Symbol", "percent": "Prozent"][rawValue]! }
}

enum MenuSource: String, CaseIterable, Identifiable {
    case session, week, higher

    var id: String { rawValue }
    var title: String { ["session": "Sitzung", "week": "Woche", "higher": "Höherer Wert"][rawValue]! }
}

@MainActor
final class Settings: ObservableObject {
    static let intervals = [2, 5, 10, 15, 30]
    static let thresholdChoices = [50, 75, 80, 90, 95]

    @Published var symbol: MenuSymbol { didSet { save("symbol", symbol.rawValue) } }
    @Published var colorMode: ColorMode { didSet { save("colorMode", colorMode.rawValue) } }
    @Published var appearance: Appearance { didSet { save("appearance", appearance.rawValue) } }
    @Published var menuContent: MenuContent { didSet { save("menuContent", menuContent.rawValue) } }
    @Published var menuSource: MenuSource { didSet { save("menuSource", menuSource.rawValue) } }
    @Published var showCountdown: Bool { didSet { save("showCountdown", showCountdown) } }
    @Published var warnEnabled: Bool { didSet { save("warnEnabled", warnEnabled) } }
    @Published var thresholds: Set<Int> { didSet { save("thresholds", thresholds.sorted()) } }
    @Published var announceReset: Bool { didSet { save("announceReset", announceReset) } }
    @Published var syncEnabled: Bool { didSet { save("syncEnabled", syncEnabled) } }
    @Published var tintSymbol: Bool { didSet { save("tintSymbol", tintSymbol) } }
    @Published var tintPercent: Bool { didSet { save("tintPercent", tintPercent) } }
    @Published var intervalMinutes: Int { didSet { save("intervalMinutes", intervalMinutes) } }

    init() {
        let defaults = UserDefaults.standard
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        symbol = value("symbol", .gauge)
        colorMode = value("colorMode", .traffic)
        appearance = value("appearance", .system)
        menuContent = value("menuContent", .both)
        func flag(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        menuSource = value("menuSource", .session)
        showCountdown = flag("showCountdown", false)
        warnEnabled = flag("warnEnabled", true)
        thresholds = Set(defaults.array(forKey: "thresholds") as? [Int] ?? [75, 90])
        announceReset = flag("announceReset", true)
        syncEnabled = flag("syncEnabled", false)
        tintSymbol = flag("tintSymbol", false)
        tintPercent = flag("tintPercent", true)
        let minutes = defaults.integer(forKey: "intervalMinutes")
        intervalMinutes = Self.intervals.contains(minutes) ? minutes : 5
    }

    var wantsNotifications: Bool { warnEnabled || announceReset }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }
}
