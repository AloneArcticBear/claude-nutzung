//claude
import Foundation

/// Ein gespeicherter Messwert der Limits.
struct HistoryPoint: Codable, Equatable {
    /// Ab diesem Rückgang in Prozentpunkten gilt ein Limit als zurückgesetzt. Weniger kann eine Korrektur sein.
    static let resetDrop = 10.0

    let date: Date
    let session: Double
    let week: Double?
    /// Fehlt bei Messwerten aus älteren Versionen.
    var sessionReset: Date?
    /// Daran erkennt die App, ob zwei Macs dasselbe Konto nutzen. Fehlt vor Version 1.9.
    var weekReset: Date?
}

extension [HistoryPoint] {
    /// Für andere Macs reichen die Stellen, an denen sich etwas ändert, und dazwischen alle 15 Minuten ein Punkt.
    func forSharing() -> [HistoryPoint] {
        var result: [HistoryPoint] = []
        var lastReset: Date?
        for index in indices {
            let point = self[index]
            func differs(_ other: HistoryPoint) -> Bool { other.session != point.session || other.week != point.week }
            let isEdge = index == startIndex || index == endIndex - 1 || differs(self[index - 1]) || differs(self[index + 1])
            guard isEdge || point.date.timeIntervalSince(result.last?.date ?? .distantPast) >= 15 * 60 else { continue }
            var kept = point
            if kept.weekReset == lastReset { kept.weekReset = nil } else { lastReset = kept.weekReset ?? lastReset }
            result.append(kept)
        }
        return result
    }

    /// Der Wochen-Reset liegt je Konto immer zur selben Zeit in der Woche.
    private static func isSameWeek(_ a: Date, _ b: Date) -> Bool {
        let week = 7 * 86_400.0, distance = abs(a.timeIntervalSince(b)).truncatingRemainder(dividingBy: week)
        return Swift.min(distance, week - distance) <= 120
    }

    /// nil, wenn der Wochen-Reset auf einer Seite noch unbekannt ist. Es zählt der letzte bekannte, denn das Konto kann wechseln.
    func isSameAccount(as other: [HistoryPoint]) -> Bool? {
        guard let own = last(where: { $0.weekReset != nil })?.weekReset,
              let theirs = other.last(where: { $0.weekReset != nil })?.weekReset else { return nil }
        return Self.isSameWeek(own, theirs)
    }

    /// Nur die Messwerte seit dem letzten Kontowechsel.
    var currentAccount: [HistoryPoint] {
        guard let current = last(where: { $0.weekReset != nil })?.weekReset,
              let change = lastIndex(where: { $0.weekReset.map { !Self.isSameWeek($0, current) } ?? false }) else { return self }
        return Array(self[(change + 1)...])
    }

    /// Füllt Lücken mit Messwerten anderer Macs. Wo eigene Werte liegen, gelten nur diese,
    /// sonst entstünden durch winzige Zeitunterschiede scheinbare Rückgänge.
    func filled(with others: [[HistoryPoint]], now: Date) -> [HistoryPoint] {
        var result = self
        for other in others where !other.isEmpty {
            var next = 0
            var added: [HistoryPoint] = []
            for point in other.sorted(by: { $0.date < $1.date })
            where now.timeIntervalSince(point.date) < History.maxAge && point.date <= now.addingTimeInterval(60) {
                while next < result.count, result[next].date < point.date { next += 1 }
                let before = next > 0 ? point.date.timeIntervalSince(result[next - 1].date) : .infinity
                let after = next < result.count ? result[next].date.timeIntervalSince(point.date) : .infinity
                if Swift.min(before, after) >= 10 * 60 { added.append(point) }
            }
            if !added.isEmpty { result = (result + added).sorted { $0.date < $1.date } }
        }
        return result
    }

    /// Ab wann der Wochenverbrauch zählt: normalerweise seit Wochenbeginn. Anthropic setzt Limits aber manchmal
    /// außer der Reihe zurück, ohne die Reset-Zeit zu ändern. Dann gilt der letzte Messwert vor dem Sprung nach unten.
    func weekStart(reset: Date) -> Date {
        let start = reset.addingTimeInterval(-7 * 86_400)
        let week = filter { $0.date >= start && $0.date < reset && $0.week != nil }
        let drop = week.indices.dropFirst().last { (week[$0 - 1].week ?? 0) - (week[$0].week ?? 0) >= HistoryPoint.resetDrop }
        return drop.map { week[$0 - 1].date } ?? start
    }
}

/// Merkt sich die abgefragten Prozentwerte, denn Claude liefert nur den aktuellen Stand.
enum History {
    static let maxAge: TimeInterval = 30 * 86_400
    private static let queue = DispatchQueue(label: "verlauf", qos: .utility)

    private static var file: URL { UsageClient.dataDirectory().appendingPathComponent("verlauf.json") }

    static func load() -> [HistoryPoint] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([HistoryPoint].self, from: data)) ?? []
    }

    static func append(_ snapshot: UsageSnapshot, to points: [HistoryPoint]) -> [HistoryPoint] {
        guard let session = snapshot.session else { return points }
        let week = snapshot.windows.first { $0.id == "seven_day" }
        var result = points.filter { snapshot.fetchedAt.timeIntervalSince($0.date) < maxAge }
        result.append(HistoryPoint(date: snapshot.fetchedAt, session: session.percent, week: week?.percent,
                                   sessionReset: session.resetsAt, weekReset: week?.resetsAt))
        // Nach 30 Tagen sind das einige Megabyte, das soll die Oberfläche nicht aufhalten.
        let target = file
        queue.async { if let data = try? JSONEncoder().encode(result) { try? data.write(to: target, options: .atomic) } }
        return result
    }
}

/// Verlauf der Sitzung als Linie für das Diagramm.
struct LinePoint: Identifiable, Equatable {
    let date: Date
    let percent: Double
    let segment: Int
    var id: Date { date }

    /// Zur Wahl stehende Zeitspannen in Stunden.
    static let spans = [6, 24, 7 * 24, 30 * 24]

    /// Höchster Stand jedes Tages. Über 30 Tage wäre eine Linie nicht mehr lesbar.
    static func dailyPeaks(_ history: [HistoryPoint], days: Int, now: Date) -> [LinePoint] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        return Dictionary(grouping: history.filter { $0.date >= start && $0.date <= now }) { calendar.startOfDay(for: $0.date) }
            .map { day, points in LinePoint(date: day, percent: points.map(\.session).max() ?? 0, segment: 0) }
            .sorted { $0.date < $1.date }
    }

    /// Lücken über 45 Minuten (Mac aus) werden nicht mit einer Linie überbrückt.
    /// Lange Zeitspannen werden ausgedünnt. Höchstwerte und Resets bleiben dabei erhalten.
    static func make(_ history: [HistoryPoint], hours: Int, now: Date) -> [LinePoint] {
        let span = Double(hours) * 3600, start = now.addingTimeInterval(-span), width = span / 300
        var result: [LinePoint] = []
        var group: [LinePoint] = []
        var segment = 0
        var previous: HistoryPoint?
        func slot(_ date: Date) -> Int { Int(date.timeIntervalSince(start) / width) }
        func finish() {
            guard let first = group.first, let last = group.last, let top = group.max(by: { $0.percent < $1.percent }) else { return }
            for point in [first, top, last] where result.last.map({ $0.date < point.date }) ?? true { result.append(point) }
            group = []
        }
        for point in history where point.date > start && point.date <= now {
            var isNew = false
            if let previous {
                let isGap = point.date.timeIntervalSince(previous.date) > 45 * 60
                if isGap { segment += 1 }
                isNew = isGap || point.session < previous.session || slot(point.date) != slot(previous.date)
            }
            if isNew { finish() }
            group.append(LinePoint(date: point.date, percent: point.session, segment: segment))
            previous = point
        }
        finish()
        return result
    }
}

/// Kennung für Nutzung ohne Projektordner. Sie steht so auch in den abgeglichenen Dateien.
let noProject = "Ohne Projekt"

func projectTitle(_ project: String) -> String { project == noProject ? tr("Ohne Projekt", "No project") : project }

/// Tokens zu einem Namen (Modell oder Projekt).
struct NamedTokens: Identifiable, Equatable {
    let name: String
    let tokens: Int
    var id: String { name }
}

struct DayTokens: Identifiable, Equatable {
    let day: Date
    let tokens: Int
    var id: Date { day }
}

/// Token-Verbrauch aus den lokalen Claude-Code-Protokollen.
/// Gelesen werden nur Modell, Zeitpunkt, Tokenzahlen und der Titel eines Gesprächs, keine Inhalte.
struct TokenStatistics: Equatable {
    struct Entry: Equatable {
        let id: String
        let date: Date
        let day: Date
        let model: String
        let project: String
        let device: String
        let deviceID: String
        let tokens: Int
        let cost: Double
        /// Kennung des Gesprächs. Fehlt bei anderen Macs vor Version 1.10.
        let session: String?

        init(id: String, date: Date, model: String, project: String, device: String,
             deviceID: String = CloudSync.ownID, tokens: Int, cost: Double, session: String? = nil) {
            self.id = id
            self.date = date
            day = Calendar.current.startOfDay(for: date)
            self.model = model
            self.project = project
            self.device = device
            self.deviceID = deviceID
            self.tokens = tokens
            self.cost = cost
            self.session = session
        }
    }

    let entries: [Entry]
    let scannedAt: Date
    /// Titel der Gespräche auf diesem Mac nach Kennung.
    var titles: [String: String] = [:]

    func only(_ device: String) -> TokenStatistics {
        TokenStatistics(entries: entries.filter { $0.device == device }, scannedAt: scannedAt, titles: titles)
    }

    func days(_ count: Int, now: Date = NetworkClock.now) -> [DayTokens] {
        let calendar = Calendar.current
        let sums = Dictionary(grouping: entries, by: \.day).mapValues { $0.reduce(0) { $0 + $1.tokens } }
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            .map { DayTokens(day: $0, tokens: sums[$0] ?? 0) }
    }

    func models(_ count: Int, now: Date = NetworkClock.now) -> [NamedTokens] { ranking(count, by: \.model, now: now) }

    func projects(_ count: Int, now: Date = NetworkClock.now) -> [NamedTokens] { ranking(count, by: \.project, now: now) }

    func devices(_ count: Int, now: Date = NetworkClock.now) -> [NamedTokens] { ranking(count, by: \.device, now: now) }

    /// Gegenwert nach API-Preisen.
    func cost(_ count: Int, now: Date = NetworkClock.now) -> Double {
        guard let first = days(count, now: now).first?.day else { return 0 }
        return entries.reduce(0) { $1.day >= first ? $0 + $1.cost : $0 }
    }

    /// Tokens nach Wochentag (0 = Montag) und Stunde der letzten 30 Tage.
    func heatmap(now: Date = NetworkClock.now) -> [[Int]] {
        var grid = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        guard let first = days(30, now: now).first?.day else { return grid }
        let calendar = Calendar.current
        for entry in entries where entry.day >= first {
            let parts = calendar.dateComponents([.weekday, .hour], from: entry.date)
            grid[((parts.weekday ?? 2) + 5) % 7][parts.hour ?? 0] += entry.tokens
        }
        return grid
    }

    private func ranking(_ count: Int, by key: KeyPath<Entry, String>, now: Date) -> [NamedTokens] {
        guard let first = days(count, now: now).first?.day else { return [] }
        return Dictionary(grouping: entries.filter { $0.day >= first }, by: { $0[keyPath: key] })
            .map { NamedTokens(name: $0.key, tokens: $0.value.reduce(0) { $0 + $1.tokens }) }
            .sorted { ($0.tokens, $1.name) > ($1.tokens, $0.name) }
    }

    /// Blockiert, daher nur im Hintergrund aufrufen. "allFiles" liest auch ältere Protokolle als 31 Tage.
    static func scan(now: Date = NetworkClock.now, allFiles: Bool = false, clock: ClockLog = ClockLog()) -> TokenStatistics {
        let root = ProcessInfo.processInfo.environment["CLAUDE_USAGE_PROJECTS"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        // Das Änderungsdatum der Dateien stammt von der Mac-Uhr.
        let oldest = allFiles ? .distantPast : Date().addingTimeInterval(-31 * 86_400)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey]
        func created(_ file: URL) -> Date { (try? file.resourceValues(forKeys: Set(keys)).creationDate).flatMap { $0 } ?? .distantFuture }
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys)?
            .compactMap { $0 as? URL }
            .filter {
                $0.pathExtension == "jsonl"
                    && (allFiles || (try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate).flatMap { $0 } ?? .distantPast > oldest)
            }
            // Eine Abzweigung enthält auch die Antworten des ursprünglichen Gesprächs. Sie zählen zum älteren.
            .map { (url: $0, created: created($0)) }.sorted { ($0.created, $0.url.path) < ($1.created, $1.url.path) }.map(\.url) ?? []

        // Eine Antwort steht oft mehrfach im Protokoll, daher zählt jede ID nur einmal.
        var byID: [String: Entry] = [:]
        let device = CloudSync.ownName
        var projectNames: [String: String] = [:]
        let formatter = ISO8601DateFormatter()
        let marker = Data("\"usage\"".utf8), titleMarker = Data("-title\"".utf8)
        var titles: [String: String] = [:], ownTitles: [String: String] = [:]
        for file in files {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let folder = projectFolder(of: file, root: root)
            let project = projectNames[folder] ?? projectName(folder: folder, data: data)
            projectNames[folder] = project
            var previous: Date?
            for line in data.split(separator: 0x0A) {
                // Titel stehen in eigenen, kurzen Zeilen. Der letzte gilt, ein selbst vergebener hat Vorrang.
                if line.count < 2000, line.range(of: titleMarker) != nil,
                   let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let session = object["sessionId"] as? String {
                    if object["type"] as? String == "ai-title" { titles[session] = object["aiTitle"] as? String }
                    if object["type"] as? String == "custom-title" { ownTitles[session] = object["customTitle"] as? String }
                }
                guard line.range(of: marker) != nil else { continue }
                autoreleasepool {
                    guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                          object["type"] as? String == "assistant",
                          let message = object["message"] as? [String: Any],
                          let id = message["id"] as? String,
                          let model = message["model"] as? String, model.hasPrefix("claude"),
                          let usage = message["usage"] as? [String: Any],
                          let stamp = object["timestamp"] as? String,
                          let written = formatter.date(from: stamp.prefix(19) + "Z")
                    else { return }
                    let date = clock.corrected(written, after: previous)
                    previous = date
                    // Cache-Lesezugriffe zählen nicht mit, sie würden alles andere überdecken.
                    let tokens = ["input_tokens", "output_tokens", "cache_creation_input_tokens"]
                        .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
                    let known = byID[id]
                    // In einer Kopie kann die Reihenfolge fehlen, die eine doppelte Uhrzeit klärt. Dann gilt der spätere Zeitpunkt.
                    let isClearer = clock.hasDeviation && known.map { tokens == $0.tokens && date.timeIntervalSince($0.date) > ClockLog.threshold } ?? false
                    if tokens > known?.tokens ?? 0 || isClearer {
                        byID[id] = Entry(id: id, date: date, model: displayName(model),
                                         project: project, device: device, tokens: tokens,
                                         cost: UsageWeight.cost(model: model, usage: usage), session: known?.session ?? object["sessionId"] as? String)
                    }
                }
            }
        }
        return TokenStatistics(entries: Array(byID.values), scannedAt: now,
                               titles: titles.merging(ownTitles) { $1 }.filter { !$0.value.isEmpty })
    }

    private static func projectFolder(of file: URL, root: URL) -> String {
        let base = root.standardizedFileURL.pathComponents.count
        let parts = file.standardizedFileURL.pathComponents
        return parts.count > base ? parts[base] : ""
    }

    /// Der Ordnername ist der Projektpfad mit "-" statt Sonderzeichen. Den echten Namen liefert
    /// das "cwd"-Feld, das genau zu diesem Ordner passt.
    private static func projectName(folder: String, data: Data) -> String {
        if folder.contains("-scratch-workspaces-") || folder.hasPrefix("-private-tmp") || folder.hasPrefix("-tmp") {
            return noProject
        }
        let marker = Data("\"cwd\"".utf8)
        for line in data.split(separator: 0x0A).lazy.filter({ $0.range(of: marker) != nil }).prefix(50) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let path = object["cwd"] as? String, encode(path) == folder else { continue }
            // Worktrees zählen zum eigentlichen Projekt.
            let project = path.components(separatedBy: "/.claude/worktrees/")[0]
            return URL(fileURLWithPath: project).lastPathComponent
        }
        return folder.split(separator: "-").last.map(String.init) ?? folder
    }

    private static func encode(_ path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// "claude-opus-4-8" wird zu "Opus 4.8", ein angehängtes Datum fällt weg.
    static func displayName(_ model: String) -> String {
        let parts = model.split(separator: "-").dropFirst().filter { !($0.count == 8 && Int($0) != nil) }
        let words = parts.filter { Int($0) == nil }.map { $0.capitalized }
        let version = parts.filter { Int($0) != nil }.joined(separator: ".")
        return (words + (version.isEmpty ? [] : [version])).joined(separator: " ")
    }
}
