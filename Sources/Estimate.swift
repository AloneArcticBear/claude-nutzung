//claude
import Foundation

/// Wert einer Antwort nach API-Preisen (Dollar pro Mio. Tokens, Stand Dezember 2026).
/// Dient als Gegenwert in der Statistik und als Gewicht für die Schätzung.
/// Annahme: Das Limit belastet Modelle und Tokenarten ungefähr im Verhältnis dieser Preise.
enum UsageWeight {
    /// Eingabepreis und Faktor für Cache-Lesezugriffe. Der erste passende Eintrag gilt.
    private static let models: [(prefix: String, input: Double, cacheRead: Double)] = [
        ("claude-fable-5-2", 8, 0.025), ("claude-fable-5-1", 10, 0.025), ("claude-fable", 10, 0.1),
        ("claude-mythos-5-2", 8, 0.025), ("claude-mythos-5-1", 10, 0.025), ("claude-mythos", 10, 0.1),
        ("claude-opus-4-1", 15, 0.1), ("claude-opus-4-2025", 15, 0.1), ("claude-opus-5-5", 4, 0.05), ("claude-opus-5-6", 4, 0.05), ("claude-opus", 5, 0.1),
        ("claude-sonnet-5-5", 2, 0.05), ("claude-sonnet-5-6", 2, 0.05), ("claude-sonnet-5", 2, 0.1),
        ("claude-sonnet", 3, 0.1), ("claude-haiku-5-5", 0.1, 0.1), ("claude-haiku", 1, 0.1),
    ]

    static func cost(model: String, usage: [String: Any]) -> Double {
        func count(_ key: String, in source: [String: Any]) -> Double { Double(source[key] as? Int ?? 0) }
        let match = models.first { model.hasPrefix($0.prefix) } ?? (prefix: "", input: 4, cacheRead: 0.1)
        let input = count("input_tokens", in: usage)
        let read = count("cache_read_input_tokens", in: usage)
        let written = count("cache_creation_input_tokens", in: usage)
        let oneHour = count("ephemeral_1h_input_tokens", in: usage["cache_creation"] as? [String: Any] ?? [:])
        var price = match.input
        if match.prefix == "claude-haiku-5-5", input + read + written > 100_000 { price *= 5 }
        if usage["speed"] as? String == "fast" { price *= 2 }
        let units = input + 5 * count("output_tokens", in: usage) + match.cacheRead * read
            + 1.25 * max(written - oneHour, 0) + 2 * oneHour
        return units * price / 1_000_000
    }
}

/// Schätzt, welcher Teil des Limits außerhalb von Claude Code auf diesem Mac verbraucht wurde.
///
/// Der Anstieg der Sitzungsprozente enthält alles, die lokalen Protokolle nur Claude Code hier.
/// Wie viel Prozent eine lokale Kosteneinheit ausmacht, wird aus den Abschnitten mit dem
/// niedrigsten Verhältnis abgelesen, denn dort lief vermutlich kaum etwas nebenbei.
struct UsageEstimate {
    struct Share: Equatable {
        struct Part: Equatable {
            let device: String
            let fraction: Double
        }

        let external: Double
        /// Anteil jedes Macs mit Claude Code.
        var devices: [Part] = []
        func part(_ device: String) -> Part? { devices.first { $0.device == device } }
        /// Anteil außerhalb in Prozent, auf 5 gerundet, damit er nicht genauer wirkt, als er ist.
        var externalPercent: Int { Self.rounded(external) }
        /// Anteile der Macs in Prozent, dahinter der Rest. Auf 5 gerundet und so verteilt, dass es zusammen 100 ergibt.
        func percents(_ macs: [String]) -> [Int] {
            let parts = macs.map { part($0)?.fraction ?? 0 }
            return Self.distribute(parts + [max(1 - parts.reduce(0, +), 0)])
        }

        /// Anteile, die zusammen 1 ergeben, als Prozent in 5er-Schritten mit der Summe 100.
        static func distribute(_ fractions: [Double]) -> [Int] {
            let values = fractions.map { $0 * 20 }
            var steps = values.map { Int(($0 + 1e-9).rounded(.down)) }
            let order = values.indices.sorted { values[$0] - Double(steps[$0]) > values[$1] - Double(steps[$1]) }
            for index in order.prefix(max(20 - steps.reduce(0, +), 0)) { steps[index] += 1 }
            return steps.map { $0 * 5 }
        }
        private static func rounded(_ value: Double) -> Int { Int((value * 20).rounded()) * 5 }
    }

    static let neededSegments = 4
    private static let segmentPercent = 5.0
    private static let minimumPercent = 10.0

    private struct Interval {
        let end: Date
        let rise: Double
        let costs: [String: Double]
        let window: Int
        var cost: Double { costs.values.reduce(0, +) }
    }

    private let intervals: [Interval]
    private let percentPerCost: Double?
    let segments: Int
    let since: Date?

    init(history: [HistoryPoint], entries: [TokenStatistics.Entry]) {
        let points = history.sorted { $0.date < $1.date }
        let costs = entries.sorted { $0.date < $1.date }
        since = points.first?.date

        var result: [Interval] = []
        var window = 0
        var next = costs.firstIndex { $0.date > points.first?.date ?? .distantFuture } ?? costs.count
        for (old, new) in zip(points, points.dropFirst()) {
            let isNewWindow = Self.isNewWindow(old, new)
            if isNewWindow { window += 1 }
            var parts: [String: Double] = [:]
            while next < costs.count, costs[next].date <= new.date {
                parts[costs[next].device, default: 0] += costs[next].cost
                next += 1
            }
            // Nach einem Reset beginnt die Zählung bei 0.
            let rise = isNewWindow ? new.session : max(new.session - old.session, 0)
            result.append(Interval(end: new.date, rise: rise, costs: parts, window: window))
        }
        intervals = result

        var ratios: [Double] = []
        for group in Dictionary(grouping: result, by: \.window).values {
            var rise = 0.0, cost = 0.0
            for interval in group {
                rise += interval.rise
                cost += interval.cost
                if rise >= Self.segmentPercent {
                    if cost > 0 { ratios.append(rise / cost) }
                    (rise, cost) = (0, 0)
                }
            }
        }
        ratios.sort()
        segments = ratios.count
        percentPerCost = ratios.count >= Self.neededSegments
            ? ratios[Int((Double(ratios.count - 1) * 0.3).rounded())] : nil
    }

    /// nil, solange für den Zeitraum zu wenig Daten vorliegen.
    func share(from start: Date) -> Share? {
        let selected = intervals.filter { $0.end >= start }
        let total = selected.reduce(0) { $0 + $1.rise }
        guard total >= Self.minimumPercent else { return nil }
        if selected.allSatisfy({ $0.cost == 0 }) { return Share(external: 1) }
        guard let percentPerCost else { return nil }
        var external = 0.0
        var devices: [String: Double] = [:]
        for group in Dictionary(grouping: selected, by: \.window).values {
            let rise = group.reduce(0) { $0 + $1.rise }
            let costs = group.reduce(into: [String: Double]()) { $0.merge($1.costs, uniquingKeysWith: +) }
            let cost = costs.values.reduce(0, +), local = min(cost * percentPerCost, rise)
            external += rise - local
            guard cost > 0 else { continue }
            for (device, own) in costs { devices[device, default: 0] += local * own / cost }
        }
        return Share(external: external / total, devices: devices.map { .init(device: $0.key, fraction: $0.value / total) }
            .sorted { ($1.fraction, $0.device) < ($0.fraction, $1.device) })
    }

    /// Anteil außerhalb von Claude Code in einem kurzen Zeitraum. nil bei zu wenig Daten.
    func external(from start: Date, to end: Date) -> Double? {
        let selected = intervals.filter { $0.end > start && $0.end <= end }
        let rise = selected.reduce(0) { $0 + $1.rise }
        guard rise >= Self.segmentPercent, let percentPerCost else { return nil }
        return 1 - min(selected.reduce(0) { $0 + $1.cost } * percentPerCost / rise, 1)
    }

    private static func isNewWindow(_ old: HistoryPoint, _ new: HistoryPoint) -> Bool {
        if new.session < old.session || new.date.timeIntervalSince(old.date) > 5 * 3600 { return true }
        guard let before = old.sessionReset, let after = new.sessionReset else { return false }
        return after.timeIntervalSince(before) > 600
    }
}
