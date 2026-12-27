//claude
import Foundation

/// Übriges Limit, das beim nächsten Reset verfällt.
enum Leftover {
    /// Ab wann sich eine Erinnerung lohnt: Vorlauf vor dem Reset und Mindestrest in Prozent.
    static let week = (lead: 48 * 3600.0, minimum: 20.0)
    static let session = (lead: 3600.0, minimum: 30.0)

    /// Wie viele volle Sitzungen in den Rest des Wochenlimits passen.
    static func fullSessions(weekPercent: Double, history: [HistoryPoint]) -> Int? {
        weekPerSession(history).map { Int(((100 - weekPercent) / $0).rounded()) }
    }

    /// Wie viel Prozent der Woche eine volle Sitzung kostet, gemessen am eigenen Verlauf.
    static func weekPerSession(_ history: [HistoryPoint]) -> Double? {
        var session = 0.0, week = 0.0
        for (old, new) in zip(history, history.dropFirst()) {
            guard let before = old.week, let after = new.week, new.session >= old.session, after >= before else { continue }
            session += new.session - old.session
            week += after - before
        }
        // Mit weniger Verlauf wäre das Verhältnis zu ungenau, denn Claude liefert nur ganze Prozent.
        guard session >= 50, week >= 5 else { return nil }
        return week / session * 100
    }

    /// Wann es sich lohnt, übriges Wochenlimit bewusst aufzubrauchen.
    enum Advice: Equatable {
        case tooEarly
        /// Die Woche wird auch so fast voll.
        case notNeeded
        /// "unused" bliebe beim bisherigen Tempo bis zum Reset übrig.
        case later(Date, unused: Double)
        case now(unused: Double)
        /// Die laufende Sitzung ist fast voll, danach geht es los.
        case afterSession(Date, unused: Double)

        func title(now: Date) -> String {
            switch self {
            case .tooEarly: return tr("Noch zu früh für eine Empfehlung", "Too early for a recommendation")
            case .notNeeded: return tr("Lohnt sich gerade nicht", "Not worth it right now")
            case .later(let date, _): return tr("Lohnt sich ab: \(relativeTime(date, now: now))", "Best time to start: \(relativeTime(date, now: now))")
            case .now: return tr("Lohnt sich jetzt", "Worth it now")
            case .afterSession(let date, _): return tr("Nächste Gelegenheit: \(relativeTime(date, now: now))", "Next chance: \(relativeTime(date, now: now))")
            }
        }

        var reason: String {
            switch self {
            case .tooEarly: return tr("Dafür muss die Woche mindestens einen Tag laufen.", "The week needs to run for at least one day first.")
            case .notNeeded: return tr("Bei deinem Tempo wird die Woche bis zum Reset auch so fast voll.", "At your pace, the week will be nearly full by the reset anyway.")
            case .later(_, let unused), .now(let unused), .afterSession(_, let unused):
                return tr("Bei deinem Tempo verfallen sonst etwa \(percentText(unused)) der Woche.", "At your pace, about \(percentText(unused)) of the week would expire unused.")
            }
        }
    }

    /// Mehr volle Sitzungen am Tag schafft kaum jemand.
    private static let sessionsPerDay = 3.0
    /// Weniger Rest ist den Aufwand nicht wert.
    private static let worthwhile = 10.0

    /// Was beim bisherigen Tempo zum Wochen-Reset übrig bliebe. Erst nach einem Tag aussagekräftig,
    /// außer das Wochenende ist schon nah, weil es kurz davor einen Sonder-Reset gab.
    static func projectedUnused(week: UsageWindow, start: Date?, now: Date) -> Double? {
        guard let reset = week.resetsAt, reset > now else { return nil }
        let left = reset.timeIntervalSince(now), elapsed = now.timeIntervalSince(start ?? reset.addingTimeInterval(-7 * 86_400))
        guard elapsed >= 86_400 || left <= self.week.lead else { return nil }
        return max(0, 100 - week.percent * (1 + left / max(elapsed, 86_400)))
    }

    static func isWorthwhile(week: UsageWindow, start: Date?, now: Date) -> Bool {
        projectedUnused(week: week, start: start, now: now).map { $0 >= worthwhile } ?? false
    }

    static func advice(for snapshot: UsageSnapshot, history: [HistoryPoint], now: Date) -> Advice? {
        guard let week = snapshot.windows.first(where: { $0.id == "seven_day" }), let reset = week.resetsAt, reset > now else { return nil }
        guard let unused = projectedUnused(week: week, start: history.weekStart(reset: reset), now: now) else { return .tooEarly }
        guard unused >= worthwhile else { return .notNeeded }
        // So früh anfangen, dass der Rest in volle Sitzungen passt. Ohne eigenen Verlauf zwei Tage vorher.
        let days = weekPerSession(history).map { max(1, unused / $0 / sessionsPerDay) } ?? 2
        let latest = reset.addingTimeInterval(-days * 86_400)
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: latest) ?? latest
        if start > now { return .later(start, unused: unused) }
        if let session = snapshot.windows.first(where: { $0.id == "five_hour" }), session.percent >= 90,
           let next = session.resetsAt, next > now, next < reset { return .afterSession(next, unused: unused) }
        return .now(unused: unused)
    }

    static func summary(resetsAt: Date, fullSessions: Int?, now: Date) -> String {
        let expiry = tr("Verfällt \(relativeTime(resetsAt, now: now)).", "Expires \(relativeTime(resetsAt, now: now)).")
        guard let fullSessions, fullSessions > 0 else { return expiry }
        return expiry + " " + tr("Volle Sitzungen damit: etwa \(fullSessions).", "Full sessions this covers: about \(fullSessions).")
    }

    struct Idea: Identifiable, Codable, Equatable {
        let id: Int
        var title: String
        var prompt: String

        var isEmpty: Bool { (title + prompt).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Vorgegebene Aufträge, die viel Limit brauchen und trotzdem etwas bringen.
    static var ideas: [Idea] {
        [
            (tr("Fehler suchen", "Find bugs"),
             tr("Prüfe dieses Projekt gründlich auf Fehler. Nenne die fünf wichtigsten mit Datei, Zeile und einem Beispiel, das sie auslöst. Ändere noch nichts.",
                "Check this project thoroughly for bugs. List the five most important ones with file, line and an example that triggers them. Don’t change anything yet.")),
            (tr("Tests ergänzen", "Add tests"),
             tr("Finde die wichtigsten Funktionen ohne Tests, schreibe Tests dafür und führe sie aus. Ändere den übrigen Code nicht.",
                "Find the most important functions that have no tests, write tests for them and run them. Don’t change any other code.")),
            (tr("Sicherheit prüfen", "Check security"),
             tr("Prüfe dieses Projekt auf Sicherheitslücken, versehentlich gespeicherte Zugangsdaten und veraltete Abhängigkeiten. Ordne die Funde nach Dringlichkeit und ändere nichts.",
                "Check this project for security holes, credentials saved by accident and outdated dependencies. Sort the findings by urgency and don’t change anything.")),
            (tr("Anleitung schreiben", "Write the docs"),
             tr("Bringe die README dieses Projekts auf den neuesten Stand: Zweck, Installation, Nutzung und bekannte Grenzen. Prüfe jeden Befehl, bevor du ihn aufnimmst.",
                "Bring this project’s README up to date: purpose, installation, usage and known limitations. Check every command before you include it.")),
            (tr("Code aufräumen", "Clean up the code"),
             tr("Finde doppelten und ungenutzten Code und vereinfache ihn in einem eigenen Branch, ohne das Verhalten zu ändern. Führe danach die Tests aus.",
                "Find duplicate and unused code and simplify it on a separate branch without changing behavior. Run the tests afterwards.")),
            (tr("Projekt verstehen", "Understand the project"),
             tr("Erkläre mir dieses Projekt Schritt für Schritt: Aufbau, Datenfluss und die drei Stellen, die am schwersten zu verstehen sind. Stelle mir danach fünf Fragen dazu.",
                "Explain this project to me step by step: structure, data flow and the three parts that are hardest to understand. Then ask me five questions about it.")),
        ].enumerated().map { Idea(id: $0.offset, title: $0.element.0, prompt: $0.element.1) }
    }
}
