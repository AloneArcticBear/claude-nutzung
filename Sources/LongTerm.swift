//claude
import Foundation

/// Verbrauch eines Tages für ein Modell und ein Projekt.
struct DayRecord: Codable, Equatable {
    let day: String
    let model: String
    let project: String
    let tokens: Int
    let cost: Double
}

/// Dauerhaft gespeicherte Tagessummen, denn Claude Code löscht seine Protokolle nach etwa 30 Tagen.
struct Archive: Codable, Equatable {
    /// Ab diesem Tag ist alles erfasst. Davor können Protokolle schon gelöscht gewesen sein.
    var completeSince: String
    var updated: String
    var days: [DayRecord]
    /// In dieser Zeitzone werden die Tage gezählt. Sie bleibt fest, sonst zählte Verbrauch nach einer Reise für zwei Tage.
    /// Fehlt in Dateien aus Version 1.3.
    var timeZone: String?
    /// Bis hier sind Tage neu gezählt, an denen die Mac-Uhr falsch ging.
    var clockCorrectedUntil: Date?
}

enum DayArchive {
    /// Etwas weniger als die 30 Tage, die Claude Code seine Protokolle behält.
    private static let logDays = 29.0

    private static var file: URL { UsageClient.dataDirectory().appendingPathComponent("tage.json") }

    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Übernimmt neue Tagessummen und liefert alles bisher Gespeicherte. Blockiert.
    static func update(with entries: [TokenStatistics.Entry], clock: ClockLog = ClockLog(), now: Date = NetworkClock.now) -> Archive {
        let stored = load()
        let zone = stored?.timeZone ?? TimeZone.current.identifier
        let result = next(stored, records(from: entries, zone: zone), now: now, zone: zone, clock: clock)
        if result != stored, let data = try? JSONEncoder().encode(result) {
            try? data.write(to: file, options: .atomic)
        }
        return result
    }

    static func next(_ stored: Archive?, _ new: [DayRecord], now: Date, zone: String? = nil, clock: ClockLog = ClockLog()) -> Archive {
        let logsSince = self.logsSince(now, zone: zone)
        // Lief die App länger nicht als die Protokolle halten, beginnt die lückenlose Zeit neu.
        let complete = stored.flatMap { $0.updated >= logsSince ? $0.completeSince : nil } ?? logsSince
        // Mit falscher Uhr gezählte Tage neu zählen, sonst bliebe dort der zu hohe Wert stehen.
        let done = stored?.clockCorrectedUntil
        let wrong = clock.spans.filter { $0.deviation != 0 && $0.until > done ?? .distantPast }
        var recount: Set<String> = []
        for span in wrong {
            for shift in [0, span.deviation] {
                for time in stride(from: span.from, to: span.until, by: 3600) { recount.insert(name(of: time.addingTimeInterval(shift), zone: zone)) }
                recount.insert(name(of: span.until.addingTimeInterval(shift), zone: zone))
            }
        }
        let kept = (stored?.days ?? []).filter { !recount.contains($0.day) || $0.day < logsSince }
        return Archive(completeSince: complete, updated: name(of: now, zone: zone), days: merge(kept, new),
                       timeZone: zone, clockCorrectedUntil: wrong.map(\.until).max() ?? done)
    }

    static func logsSince(_ now: Date, zone: String? = nil) -> String {
        name(of: now.addingTimeInterval(-logDays * 86_400), zone: zone)
    }

    /// Der größere Tageswert gewinnt: Sind Protokolle schon gelöscht, bleibt die alte Summe stehen.
    static func merge(_ stored: [DayRecord], _ new: [DayRecord]) -> [DayRecord] {
        var days = Dictionary(grouping: stored, by: \.day)
        for (day, records) in Dictionary(grouping: new, by: \.day)
        where records.reduce(0, { $0 + $1.tokens }) >= days[day]?.reduce(0, { $0 + $1.tokens }) ?? 0 {
            days[day] = records
        }
        return sorted(days.values.flatMap { $0 })
    }

    static func records(from entries: [TokenStatistics.Entry], zone: String? = nil) -> [DayRecord] {
        struct Key: Hashable { let day: Date, model: String, project: String }
        let calendar = self.calendar(zone)
        return sorted(Dictionary(grouping: entries) { Key(day: calendar.startOfDay(for: $0.date), model: $0.model, project: $0.project) }
            .map { key, group in
                // Gerundet, damit die Reihenfolge der Summanden keine Scheinänderung erzeugt.
                DayRecord(day: name(of: key.day, zone: zone), model: key.model, project: key.project,
                          tokens: group.reduce(0) { $0 + $1.tokens },
                          cost: (group.reduce(0) { $0 + $1.cost } * 10_000).rounded() / 10_000)
            })
    }

    private static func sorted(_ records: [DayRecord]) -> [DayRecord] {
        records.sorted { ($0.day, $0.project, $0.model) < ($1.day, $1.project, $1.model) }
    }

    private static func load() -> Archive? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let archive = try? JSONDecoder().decode(Archive.self, from: data) { return archive }
        // Unlesbares nie überschreiben, sondern beiseitelegen.
        let backup = file.deletingLastPathComponent().appendingPathComponent("tage-defekt-\(Int(NetworkClock.now.timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: backup)
        return nil
    }

    /// Ohne Angabe gilt die aktuelle Zeitzone, auch wenn sie sich bei laufender App ändert.
    private static func calendar(_ zone: String? = nil) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? Calendar.current.timeZone
        return calendar
    }

    static func name(of day: Date, zone: String? = nil) -> String {
        let parts = calendar(zone).dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(of name: String) -> Date? {
        let parts = name.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar().date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

struct MonthTokens: Identifiable, Equatable {
    let month: Date
    let tokens: Int
    let cost: Double
    var id: Date { month }
    var shortName: String { month.formatted(Date.FormatStyle(locale: appLocale).month(.abbreviated)) }
    var name: String { month.formatted(Date.FormatStyle(locale: appLocale).month(.wide)) }
}

/// Langzeit-Statistik aus den gespeicherten Tagessummen aller Macs.
struct LongTerm: Equatable {
    struct Row: Equatable {
        let day: Date
        let device: String
        let model: String
        let project: String
        let tokens: Int
        let cost: Double
    }

    let rows: [Row]
    /// Ab diesem Tag sind die Daten aller Macs vollständig.
    let completeSince: Date

    private init(rows: [Row], completeSince: Date) {
        self.rows = rows
        self.completeSince = completeSince
    }

    func only(_ device: String) -> LongTerm {
        LongTerm(rows: rows.filter { $0.device == device }, completeSince: completeSince)
    }

    /// Die letzten 30 Tage anderer Macs kommen aus den einzelnen Antworten, weil Doppeltes dort
    /// sicher erkannt wird. Davor zählen ihre Tagessummen, völlig gleiche Zeilen nur einmal.
    init(own archive: Archive, others: [CloudSync.File], entries: [TokenStatistics.Entry], now: Date) {
        struct Key: Hashable { let day: String, model: String, project: String, tokens: Int }
        func key(_ record: DayRecord) -> Key {
            Key(day: record.day, model: record.model, project: record.project, tokens: record.tokens)
        }
        func row(_ record: DayRecord, _ device: String) -> Row? {
            DayArchive.date(of: record.day).map {
                Row(day: $0, device: device, model: record.model, project: record.project,
                    tokens: record.tokens, cost: record.cost)
            }
        }
        let own = archive.days
        var known = Set(own.map(key))
        var rows = own.compactMap { row($0, CloudSync.ownName) }
        let recentStart = DayArchive.name(of: now.addingTimeInterval(-30 * 86_400))
        for file in others {
            let recent = DayArchive.records(from: entries.filter { $0.deviceID == file.device.id })
            let older = (file.days ?? recent).filter { $0.day < recentStart && known.insert(key($0)).inserted }
            rows += (older + recent.filter { $0.day >= recentStart }).compactMap { row($0, file.device.name) }
        }
        self.rows = rows.sorted { ($0.day, $0.device) < ($1.day, $1.device) }
        let complete = [archive.completeSince] + others.map { $0.completeSince ?? DayArchive.logsSince($0.device.updated) }
        completeSince = complete.max().flatMap(DayArchive.date) ?? now
    }

    /// Höchstens zwölf Monate, beginnend mit dem ersten, für den es Daten gibt.
    func months(now: Date = NetworkClock.now) -> [MonthTokens] {
        let groups = Dictionary(grouping: rows) { Self.monthStart($0.day) }
        let current = Self.monthStart(now)
        guard let first = groups.keys.min() else { return [MonthTokens(month: current, tokens: 0, cost: 0)] }
        return (0..<12).reversed().map { Self.month(current, offset: -$0) }.filter { $0 >= first }.map { month in
            let group = groups[month] ?? []
            return MonthTokens(month: month, tokens: group.reduce(0) { $0 + $1.tokens },
                               cost: group.reduce(0) { $0 + $1.cost })
        }
    }

    func ranking(by key: KeyPath<Row, String>, now: Date = NetworkClock.now) -> [NamedTokens] {
        let start = Self.month(Self.monthStart(now), offset: -11)
        return Dictionary(grouping: rows.filter { $0.day >= start }) { $0[keyPath: key] }
            .map { NamedTokens(name: $0.key, tokens: $0.value.reduce(0) { $0 + $1.tokens }) }
            .sorted { ($0.tokens, $1.name) > ($1.tokens, $0.name) }
    }

    /// Vergleicht nur abgeschlossene Tage: den laufenden Monat mit dem gleichen Zeitraum des Vormonats.
    /// Am Monatsersten stehen sich die beiden letzten vollen Monate gegenüber.
    /// nil, solange der Vormonat nicht vollständig erfasst ist.
    func comparison(now: Date = NetworkClock.now) -> String? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let thisMonth = Self.monthStart(now)
        let doneDays = calendar.dateComponents([.day], from: thisMonth, to: today).day ?? 0
        let current = doneDays == 0 ? Self.month(thisMonth, offset: -1) : thisMonth
        let previous = Self.month(current, offset: -1)
        let previousName = MonthTokens(month: previous, tokens: 0, cost: 0).name
        guard completeSince <= previous else { return nil }
        let previousEnd = doneDays == 0 ? current
            : min(calendar.date(byAdding: .day, value: doneDays, to: previous) ?? current, current)
        let new = tokens(from: current, to: doneDays == 0 ? thisMonth : today)
        guard let change = changeText(new, comparedTo: tokens(from: previous, to: previousEnd)) else { return nil }
        let name = MonthTokens(month: current, tokens: 0, cost: 0).name
        return doneDays == 0
            ? tr("\(name): \(change) im \(previousName).", "\(name): \(change) in \(previousName).")
            : tr("\(name) bisher: \(change) im gleichen Zeitraum im \(previousName).",
                 "\(name) so far: \(change) in the same period of \(previousName).")
    }

    /// Hinweis, solange die Monatsansicht noch lückenhafte Monate zeigt.
    func coverageNote(now: Date = NetworkClock.now) -> String? {
        guard let first = months(now: now).first?.month, completeSince > first else { return nil }
        let day = completeSince.formatted(Date.FormatStyle(locale: appLocale).day().month(.wide).year())
        return tr("Vollständig erst ab \(day). Ältere Protokolle hatte Claude Code zum Teil schon gelöscht.",
                  "Complete only from \(day). Claude Code had already deleted some of the older logs.")
    }

    /// Trennzeichen passend zur Region, damit Numbers und Excel die Spalten erkennen.
    func csv(decimalSeparator: String = Locale.current.decimalSeparator ?? ".") -> String {
        let separator = decimalSeparator == "," ? ";" : ","
        func field(_ text: String) -> String {
            text.contains { "\"\n\r\(separator)".contains($0) } ? "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\"" : text
        }
        let header = [tr("Datum", "Date"), "Mac", tr("Projekt", "Project"), tr("Modell", "Model"), "Tokens",
                      tr("Gegenwert in Dollar", "API value in USD")]
        let lines = rows.map { row in
            [DayArchive.name(of: row.day), row.device, projectTitle(row.project), row.model, String(row.tokens),
             String(format: "%.4f", row.cost).replacingOccurrences(of: ".", with: decimalSeparator)]
        }
        // Mit BOM erkennt Excel die Umlaute.
        return "\u{FEFF}" + ([header] + lines).map { $0.map(field).joined(separator: separator) }.joined(separator: "\r\n") + "\r\n"
    }

    private func tokens(from start: Date, to end: Date) -> Int {
        rows.reduce(0) { $1.day >= start && $1.day < end ? $0 + $1.tokens : $0 }
    }

    private static func monthStart(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.era, .year, .month], from: date)) ?? date
    }

    private static func month(_ start: Date, offset: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: offset, to: start) ?? start
    }
}
