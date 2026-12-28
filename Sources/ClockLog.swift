//claude
import Foundation

/// Merkt sich, wann die Mac-Uhr falsch ging. Claude Code schreibt seine Protokolle mit der Mac-Uhr,
/// damit lassen sich deren Zeitstempel nachträglich richtigstellen.
struct ClockLog: Codable, Equatable {
    /// Beobachteter Zeitraum in Internetzeit. "deviation" sagt, um wie viele Sekunden der Mac vorging.
    struct Span: Codable, Equatable {
        var from: Date
        var until: Date
        var deviation: TimeInterval
    }

    /// Kleinere Abweichungen spielen für die Statistik keine Rolle.
    static let threshold = 60.0
    private static let maxAge = 40 * 86_400.0

    var spans: [Span] = []

    var hasDeviation: Bool { spans.contains { $0.deviation != 0 } }

    /// Liefert true, wenn sich die Abweichung geändert hat.
    mutating func record(_ deviation: TimeInterval, now: Date) -> Bool {
        let value = abs(deviation) < Self.threshold ? 0 : deviation
        if let last = spans.last, abs(last.deviation - value) < Self.threshold / 2 {
            spans[spans.count - 1].until = max(last.until, now)
            return false
        }
        let isChange = !spans.isEmpty || value != 0
        spans.append(Span(from: max(now, spans.last?.until ?? now), until: now, deviation: value))
        // Älteres braucht niemand mehr, die Protokolle sind dann gelöscht.
        spans.removeAll { now.timeIntervalSince($0.until) > Self.maxAge }
        return isChange
    }

    /// Rechnet einen Zeitstempel der Mac-Uhr in die richtige Zeit um. Nach dem Zurückstellen kommt dieselbe
    /// Uhrzeit zweimal vor, dann entscheidet der vorige Eintrag derselben Datei.
    func corrected(_ stamp: Date, after previous: Date?) -> Date {
        guard hasDeviation, let first = spans.first else { return stamp }
        // Vor der ersten Beobachtung gilt die Uhr als richtig. Lücken zwischen zwei Beobachtungen gehören zu beiden.
        let all = [Span(from: .distantPast, until: first.from, deviation: 0)] + spans
        var matches: [Date] = []
        for index in all.indices {
            let time = stamp.addingTimeInterval(-all[index].deviation)
            let start = index == 0 ? .distantPast : all[index - 1].until
            let end = index + 1 < all.count ? all[index + 1].from : .distantFuture
            if time >= start.addingTimeInterval(-5), time <= end.addingTimeInterval(5) { matches.append(time) }
        }
        matches.sort()
        guard let previous else { return matches.first ?? stamp }
        return matches.first { $0 >= previous.addingTimeInterval(-Self.threshold) } ?? matches.last ?? stamp
    }

    // MARK: Datei

    private static var file: URL { UsageClient.dataDirectory().appendingPathComponent("uhr.json") }

    static func load() -> ClockLog {
        guard let data = try? Data(contentsOf: file) else { return ClockLog() }
        return (try? JSONDecoder().decode(ClockLog.self, from: data)) ?? ClockLog()
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.file, options: .atomic) }
    }
}
