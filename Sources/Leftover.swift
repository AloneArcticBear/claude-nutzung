//claude
import Foundation

/// Übriges Limit, das beim nächsten Reset verfällt.
enum Leftover {
    /// Ab wann sich eine Erinnerung lohnt: Vorlauf vor dem Reset und Mindestrest in Prozent.
    static let week = (lead: 48 * 3600.0, minimum: 20.0)
    static let session = (lead: 3600.0, minimum: 30.0)

    /// Wie viele volle Sitzungen in den Rest des Wochenlimits passen, gemessen am eigenen Verlauf.
    static func fullSessions(weekPercent: Double, history: [HistoryPoint]) -> Int? {
        var session = 0.0, week = 0.0
        for (old, new) in zip(history, history.dropFirst()) {
            guard let before = old.week, let after = new.week, new.session >= old.session, after >= before else { continue }
            session += new.session - old.session
            week += after - before
        }
        // Mit weniger Verlauf wäre das Verhältnis zu ungenau, denn Claude liefert nur ganze Prozent.
        guard session >= 50, week >= 5 else { return nil }
        return Int(((100 - weekPercent) / (week / session * 100)).rounded())
    }

    static func summary(resetsAt: Date, fullSessions: Int?, now: Date) -> String {
        let expiry = tr("Verfällt \(relativeTime(resetsAt, now: now)).", "Expires \(relativeTime(resetsAt, now: now)).")
        guard let fullSessions, fullSessions > 0 else { return expiry }
        return expiry + " " + tr("Volle Sitzungen damit: etwa \(fullSessions).", "Full sessions this covers: about \(fullSessions).")
    }

    struct Idea: Identifiable {
        let id: Int
        let title: String
        let prompt: String
    }

    /// Aufträge, die viel Limit brauchen und trotzdem etwas bringen.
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
