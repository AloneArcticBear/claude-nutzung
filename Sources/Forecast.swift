//claude
import Foundation

let german = Locale(identifier: "de_DE")

/// "heute um 16:20", "morgen um 09:00" oder "Mittwoch, 30. Dez. um 11:07".
func relativeTime(_ date: Date, now: Date = Date()) -> String {
    let calendar = Calendar.current
    let time = date.formatted(Date.FormatStyle(locale: german).hour().minute())
    if calendar.isDate(date, inSameDayAs: now) { return "heute um \(time)" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return "morgen um \(time)"
    }
    return "\(date.formatted(Date.FormatStyle(locale: german).weekday(.wide).day().month())) um \(time)"
}

/// Restzeit für die Menüleiste: "1:15 h", ab einem Tag "3 T".
func countdown(to date: Date, now: Date = Date()) -> String? {
    let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
    guard minutes > 0 else { return nil }
    if minutes >= 24 * 60 { return "\(minutes / (24 * 60)) T" }
    return "\(minutes / 60):\(String(format: "%02d", minutes % 60)) h"
}

/// Hochrechnung, ob ein Limit vor dem Reset voll ist.
enum Forecast: Equatable {
    case reached
    case fullAt(Date)
    case lastsUntilReset

    var text: String {
        switch self {
        case .reached: return "Limit erreicht"
        case .fullAt(let date): return "Bei diesem Tempo \(relativeTime(date)) voll"
        case .lastsUntilReset: return "Reicht bei diesem Tempo bis zum Reset"
        }
    }

    /// Sitzung: Tempo der letzten Stunde. Alle anderen Fenster: Durchschnitt seit Wochenbeginn.
    static func make(for window: UsageWindow, history: [HistoryPoint], now: Date) -> Forecast? {
        guard let reset = window.resetsAt, reset > now, window.id != "extra_usage" else { return nil }
        if window.percent >= 100 { return .reached }

        let start: Date
        let rise: Double
        if window.id == "five_hour" {
            var points = history.filter { $0.date > max(now.addingTimeInterval(-3600), reset.addingTimeInterval(-5 * 3600)) && $0.date <= now }
            // Nur Messwerte seit dem letzten Reset.
            if let drop = points.indices.dropFirst().last(where: { points[$0].session < points[$0 - 1].session }) {
                points = Array(points[drop...])
            }
            guard let first = points.first, now.timeIntervalSince(first.date) >= 10 * 60 else { return nil }
            start = first.date
            rise = window.percent - first.session
        } else {
            start = reset.addingTimeInterval(-7 * 86_400)
            guard now.timeIntervalSince(start) >= 12 * 3600 else { return nil }
            rise = window.percent
        }
        guard rise > 0 else { return .lastsUntilReset }
        let full = now.addingTimeInterval((100 - window.percent) / rise * now.timeIntervalSince(start))
        return full < reset ? .fullAt(full) : .lastsUntilReset
    }
}
