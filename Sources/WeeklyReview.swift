//claude
import Foundation

/// Rückblick am Sonntagabend.
enum WeeklyReview {
    /// Der fällige Sonntag um 18 Uhr. War der Mac aus, lässt er sich 36 Stunden lang nachholen.
    static func due(now: Date, last: Date?) -> Date? {
        let sunday = DateComponents(hour: 18, minute: 0, second: 0, weekday: 1)
        guard let scheduled = Calendar.current.nextDate(after: now.addingTimeInterval(1), matching: sunday,
                                                        matchingPolicy: .nextTime, direction: .backward),
              now.timeIntervalSince(scheduled) < 36 * 3600, last.map({ $0 < scheduled }) ?? true else { return nil }
        return scheduled
    }

    /// nil, wenn es in der Woche keine Nutzung gab.
    static func message(entries: [TokenStatistics.Entry], scheduled: Date, now: Date) -> NotificationPlanner.Message? {
        let calendar = Calendar.current
        let sunday = calendar.startOfDay(for: scheduled)
        guard let monday = calendar.date(byAdding: .day, value: -6, to: sunday),
              let nextMonday = calendar.date(byAdding: .day, value: 1, to: sunday),
              let lastMonday = calendar.date(byAdding: .day, value: -7, to: monday) else { return nil }
        let end = min(now, nextMonday)
        let week = entries.filter { $0.date >= monday && $0.date < end }
        let total = week.reduce(0) { $0 + $1.tokens }
        guard total > 0 else { return nil }
        // Die Vorwoche zählt nur bis zum gleichen Zeitpunkt.
        let previousEnd = end.addingTimeInterval(monday.timeIntervalSince(lastMonday) * -1)
        let previous = entries.reduce(0) { $1.date >= lastMonday && $1.date < previousEnd ? $0 + $1.tokens : $0 }

        func top<Key: Hashable>(_ key: (TokenStatistics.Entry) -> Key) -> Key? {
            Dictionary(grouping: week, by: key).mapValues { $0.reduce(0) { $0 + $1.tokens } }
                .max { $0.value < $1.value }?.key
        }
        var parts = [changeText(total, comparedTo: previous).map {
            tr("\(compact(total)) Tokens, \($0) in der Woche davor.", "\(compact(total)) tokens, \($0) the week before.")
        } ?? tr("\(compact(total)) Tokens.", "\(compact(total)) tokens.")]
        if let project = top({ $0.project }) {
            parts.append(tr("Top-Projekt: \(projectTitle(project)).", "Top project: \(projectTitle(project))."))
        }
        if let day = top({ $0.day }) {
            let name = day.formatted(Date.FormatStyle(locale: appLocale).weekday(.wide))
            parts.append(tr("Aktivster Tag: \(name).", "Busiest day: \(name)."))
        }
        return .init(id: "weekly-review", title: tr("Deine Woche mit Claude Code", "Your week with Claude Code"),
                     body: parts.joined(separator: " "))
    }
}
