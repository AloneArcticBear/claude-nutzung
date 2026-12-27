//claude
import Foundation

/// "heute um 16:20", "morgen um 09:00" oder "Mittwoch, 30. Dez. um 11:07".
func relativeTime(_ date: Date, now: Date = NetworkClock.now, shortDay: Bool = false) -> String {
    let calendar = Calendar.current
    let time = date.formatted(Date.FormatStyle(locale: appLocale).hour().minute())
    if calendar.isDate(date, inSameDayAs: now) { return tr("heute um \(time)", "today at \(time)") }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return tr("morgen um \(time)", "tomorrow at \(time)")
    }
    let day = date.formatted(Date.FormatStyle(locale: appLocale).weekday(shortDay ? .abbreviated : .wide).day().month())
    return tr("\(day) um \(time)", "\(day) at \(time)")
}

/// Restzeit für die Menüleiste: "1:15 h", ab einem Tag "3 T".
func countdown(to date: Date, now: Date = NetworkClock.now) -> String? {
    let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
    guard minutes > 0 else { return nil }
    if minutes >= 24 * 60 { return tr("\(minutes / (24 * 60)) T", "\(minutes / (24 * 60)) d") }
    return "\(minutes / 60):\(String(format: "%02d", minutes % 60)) h"
}

/// Restzeit im Fenster: "47 Min.", "1 Std., 47 Min." oder ab einem Tag "5 Tg., 18 Std.".
func remainingTime(until date: Date, now: Date = NetworkClock.now) -> String? {
    let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
    guard minutes > 0 else { return nil }
    let shown = minutes >= 24 * 60 ? minutes / 60 * 60 : minutes
    return Duration.seconds(shown * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated).locale(appLocale))
}

/// Hochrechnung, ob ein Limit vor dem Reset voll ist.
enum Forecast: Equatable {
    case reached
    case fullAt(Date)
    case lastsUntilReset

    var text: String {
        switch self {
        case .reached: return tr("Limit erreicht", "Limit reached")
        case .fullAt(let date): return tr("Bei diesem Tempo \(relativeTime(date)) voll", "At this pace, full \(relativeTime(date))")
        case .lastsUntilReset: return tr("Reicht bei diesem Tempo bis zum Reset", "At this pace, it lasts until the reset")
        }
    }

    /// Mit Restzeit bis zum vollen Limit, die längste Fassung zuerst. Das Fenster nimmt die erste, die in eine Zeile passt.
    func lines(now: Date = NetworkClock.now) -> [String] {
        guard case .fullAt(let date) = self, let rest = remainingTime(until: date, now: now) else { return [text] }
        let left = " · " + tr("noch \(rest)", "\(rest) left")
        let long = relativeTime(date, now: now), short = relativeTime(date, now: now, shortDay: true)
        return [tr("Bei diesem Tempo \(long) voll", "At this pace, full \(long)"), tr("Bei diesem Tempo \(short) voll", "At this pace, full \(short)"),
                tr("Voll \(long)", "Full \(long)"), tr("Voll \(short)", "Full \(short)")].map { $0 + left }
    }

    /// Sitzung: Tempo der letzten Stunde. Alle anderen Fenster: Durchschnitt seit Wochenbeginn oder Sonder-Reset.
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
            start = history.weekStart(reset: reset)
            guard now.timeIntervalSince(start) >= 12 * 3600 else { return nil }
            rise = window.percent
        }
        guard rise > 0 else { return .lastsUntilReset }
        let full = now.addingTimeInterval((100 - window.percent) / rise * now.timeIntervalSince(start))
        return full < reset ? .fullAt(full) : .lastsUntilReset
    }
}
