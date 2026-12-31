//claude
import Foundation

/// Ein zusammenhängender Anstieg des Sitzungslimits.
struct Rise: Equatable {
    let start: Date
    let end: Date
    /// Zuwachs in Prozentpunkten.
    let percent: Double

    private struct Step {
        let start: Date
        let end: Date
        let percent: Double
        let window: Int
    }

    /// Einzelne Stufen zwischen je zwei Messwerten.
    private static func steps(_ history: [HistoryPoint], from: Date, to: Date) -> [Step] {
        var result: [Step] = []
        var window = 0
        for (old, new) in zip(history, history.dropFirst()) where new.date >= from && old.date <= to {
            let isReset = old.session - new.session >= HistoryPoint.resetDrop
                || (old.sessionReset.map { new.date >= $0 && new.sessionReset != $0 } ?? (new.date.timeIntervalSince(old.date) > 5 * 3600))
            if isReset { window += 1 }
            let percent = isReset ? new.session : new.session - old.session
            guard percent > 0 else { continue }
            // Nach einem Reset zählt frühestens der Beginn des neuen Fensters.
            let opened = isReset ? (new.sessionReset ?? new.date).addingTimeInterval(-5 * 3600) : old.date
            result.append(Step(start: min(max(old.date, opened), new.date), end: new.date, percent: percent, window: window))
        }
        return result
    }

    /// Der Anstieg an der angeklickten Stelle. Je länger die gezeigte Zeitspanne, desto großzügiger wird gesucht.
    static func find(in history: [HistoryPoint], at time: Date, hours: Int) -> Rise? {
        let span = Double(hours) * 3600
        let reach = span / 24, pause = max(10 * 60, span / 48), limit = span / 12
        let steps = steps(history, from: time.addingTimeInterval(-limit - reach), to: time.addingTimeInterval(limit + reach))
        func distance(_ step: Step) -> Double { max(step.start.timeIntervalSince(time), time.timeIntervalSince(step.end), 0) }
        guard let middle = steps.indices.min(by: { distance(steps[$0]) < distance(steps[$1]) }), distance(steps[middle]) <= reach else { return nil }
        func belongs(_ a: Step, _ b: Step) -> Bool { a.window == b.window && b.start.timeIntervalSince(a.end) <= pause }
        var (first, last) = (middle, middle)
        while first > 0, belongs(steps[first - 1], steps[first]), time.timeIntervalSince(steps[first - 1].start) <= limit { first -= 1 }
        while last + 1 < steps.count, belongs(steps[last], steps[last + 1]), steps[last + 1].end.timeIntervalSince(time) <= limit { last += 1 }
        return Rise(start: steps[first].start, end: steps[last].end, percent: steps[first...last].reduce(0) { $0 + $1.percent })
    }

    /// Alles, was an einem Tag dazukam.
    static func day(_ time: Date, in history: [HistoryPoint]) -> Rise? {
        let calendar = Calendar.current, start = calendar.startOfDay(for: time)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let percent = steps(history, from: start, to: end).filter { $0.end >= start && $0.end < end }.reduce(0) { $0 + $1.percent }
        return percent > 0 ? Rise(start: start, end: end, percent: percent) : nil
    }
}

/// Verbrauch eines Gesprächs in Claude Code. Subagenten zählen zu dem Gespräch, das sie gestartet hat.
struct Conversation: Identifiable, Equatable {
    let id: String
    /// Nur bei Gesprächen auf diesem Mac bekannt, Titel werden nicht mit anderen Macs geteilt.
    let title: String?
    let project: String
    let device: String
    /// Das teuerste zuerst.
    let models: [String]
    let tokens: Int
    let cost: Double
    let last: Date
}

extension TokenStatistics {
    /// Gespräche mit Verbrauch nach "start" bis einschließlich "end", das teuerste zuerst.
    /// Sortiert wird nach Gegenwert, denn das Limit hängt auch vom Modell und vom Cache ab, nicht nur von den Tokens.
    func conversations(after start: Date, until end: Date = .distantFuture, without accounts: Set<String> = []) -> [Conversation] {
        let used = entries.filter { $0.date > start && $0.date <= end && !accounts.contains($0.deviceID) }
        // Ohne Kennung (andere Macs vor Version 1.10) bleibt nur das Projekt.
        return Dictionary(grouping: used) { $0.session ?? "\($0.deviceID)|\($0.project)" }.map { id, entries in
            func ranked(_ key: KeyPath<Entry, String>) -> [String] {
                Dictionary(grouping: entries) { $0[keyPath: key] }.mapValues { $0.reduce(0) { $0 + $1.cost } }
                    .sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
            }
            return Conversation(id: id, title: titles[id], project: ranked(\.project)[0], device: ranked(\.device)[0], models: ranked(\.model),
                                tokens: entries.reduce(0) { $0 + $1.tokens }, cost: entries.reduce(0) { $0 + $1.cost },
                                last: entries.map(\.date).max() ?? start)
        }
        .sorted { ($1.cost, $0.id) < ($0.cost, $1.id) }
    }

    /// Die teuersten Gespräche der letzten Tage. Nutzung ohne Kennung lässt sich keinem Gespräch zuordnen.
    func topConversations(_ count: Int, now: Date = NetworkClock.now) -> [Conversation] {
        guard let first = days(count, now: now).first?.day else { return [] }
        return TokenStatistics(entries: entries.filter { $0.session != nil }, scannedAt: scannedAt, titles: titles)
            .conversations(after: first.addingTimeInterval(-0.001))
    }
}

/// Verteilt einen Anstieg auf die Gespräche dieser Zeit.
struct Cause: Equatable {
    struct Part: Identifiable, Equatable {
        /// nil steht für weitere Gespräche.
        let conversation: Conversation?
        let percent: Int
        var id: String { conversation?.id ?? "rest" }
    }

    let rise: Rise
    let parts: [Part]
    let restCount: Int
    /// Geschätzter Anteil von claude.ai und anderen Geräten. nil, solange das nicht abzuschätzen ist.
    let external: Int?

    init(rise: Rise, statistics: TokenStatistics, estimate: UsageEstimate?, otherAccounts: Set<String>, limit: Int = 4) {
        self.rise = rise
        let all = statistics.conversations(after: rise.start, until: rise.end, without: otherAccounts)
        let total = all.reduce(0) { $0 + $1.cost }
        guard total > 0 else {
            (parts, restCount, external) = ([], 0, nil)
            return
        }
        let outside = estimate?.external(from: rise.start, to: rise.end)
        // Eine einzelne übrige Zeile braucht genauso viel Platz wie das Gespräch selbst.
        let shown = all.count == limit + 1 ? all : Array(all.prefix(limit)), hidden = all.dropFirst(shown.count)
        let inside = 1 - (outside ?? 0)
        let percents = UsageEstimate.Share.distribute(
            (shown.map(\.cost) + [hidden.reduce(0) { $0 + $1.cost }]).map { $0 / total * inside } + [outside ?? 0])
        parts = zip(shown, percents).map { Part(conversation: $0, percent: $1) }
            + (hidden.isEmpty ? [] : [Part(conversation: nil, percent: percents[shown.count])])
        restCount = hidden.count
        external = outside.map { _ in percents[shown.count + 1] }
    }
}
