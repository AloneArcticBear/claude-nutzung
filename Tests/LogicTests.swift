//claude
// Kleine Logiktests ohne Xcode. Aufruf: ./test.sh
import Foundation

@main
enum LogicTests {
    static var failures = 0

    static func check(_ condition: Bool, _ name: String) {
        print(condition ? "ok    \(name)" : "FEHLT \(name)")
        if !condition { failures += 1 }
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func after(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }
    static func session(_ percent: Double, resetIn minutes: Double) -> UsageWindow {
        UsageWindow(id: "five_hour", percent: percent, resetsAt: after(minutes))
    }
    static func snapshot(_ window: UsageWindow) -> UsageSnapshot {
        UsageSnapshot(plan: "pro", windows: [window], fetchedAt: now)
    }

    static func main() {
        Language.current = .german
        notifications()
        forecastWarning()
        forecast()
        formatting()
        longTerm()
        weeklyReview()
        updates()
        english()
        MainActor.assumeIsolated { languageChoice() }
        exit(failures == 0 ? 0 : 1)
    }

    static func notifications() {
        var planner = NotificationPlanner()
        func send(_ percent: Double, _ reset: Double, _ levels: Set<Int> = [75, 90], announce: Bool = true) -> [String] {
            planner.messages(for: snapshot(session(percent, resetIn: reset)), thresholds: levels, announceReset: announce).map(\.id)
        }
        check(send(50, 100) == [], "unter der Schwelle keine Mitteilung")
        check(send(76, 100) == ["five_hour-75"], "75 % meldet")
        check(send(80, 100) == [], "75 % meldet nur einmal")
        check(send(80, 100.5) == [], "leicht schwankende Reset-Zeit gilt nicht als Reset")
        check(send(92, 100) == ["five_hour-90"], "90 % meldet")
        check(send(3, 400) == ["five_hour-frei"], "nach Warnung: wieder frei")
        check(send(4, 400) == [], "wieder frei nur einmal")
        check(send(2, 700) == [], "Reset ohne vorherige Warnung bleibt still")
        check(send(95, 700) == ["five_hour-90"], "Sprung meldet nur die höchste Schwelle")
        check(send(1, 1000, announce: false) == [], "Reset-Meldung abschaltbar")
        check(send(99, 1000, []) == [], "Warnungen abschaltbar")
        let copy = try? JSONDecoder().decode(NotificationPlanner.self, from: JSONEncoder().encode(planner))
        check(copy == planner, "Zustand übersteht einen Neustart")
    }

    static func forecast() {
        func point(_ minutes: Double, _ percent: Double) -> HistoryPoint {
            HistoryPoint(date: after(minutes), session: percent, week: nil)
        }
        func make(_ window: UsageWindow, _ history: [HistoryPoint] = []) -> Forecast? {
            Forecast.make(for: window, history: history, now: now)
        }
        // 20 Punkte in 30 Minuten, noch 40 übrig: voll in 60 Minuten.
        let history = [point(-30, 40), point(-15, 50), point(0, 60)]
        if case .fullAt(let date)? = make(session(60, resetIn: 120), history) {
            check(abs(date.timeIntervalSince(after(60))) < 1, "Sitzung voll in 60 Minuten")
        } else { check(false, "Sitzung voll in 60 Minuten") }
        check(make(session(60, resetIn: 50), history) == .lastsUntilReset, "Reset kommt vorher")
        check(make(session(60, resetIn: 120), [point(-5, 55)]) == nil, "zu wenig Verlauf")
        check(make(session(60, resetIn: 120), [point(-40, 60), point(0, 60)]) == .lastsUntilReset, "Pause reicht")
        check(make(session(100, resetIn: 120), history) == .reached, "Limit erreicht")
        check(make(session(10, resetIn: 290), [point(-30, 90), point(-8, 2), point(0, 10)]) == nil, "alte Sitzung zählt nicht mit")
        let day = 24 * 60.0
        func week(_ percent: Double, _ resetInDays: Double) -> UsageWindow {
            UsageWindow(id: "seven_day", percent: percent, resetsAt: after(resetInDays * day))
        }
        // 60 % nach 3 Tagen: voll nach 2 weiteren Tagen.
        if case .fullAt(let date)? = make(week(60, 4)) {
            check(abs(date.timeIntervalSince(after(2 * day))) < 1, "Woche voll in 2 Tagen")
        } else { check(false, "Woche voll in 2 Tagen") }
        check(make(week(20, 4)) == .lastsUntilReset, "Woche reicht")
        check(make(week(5, 6.8)) == nil, "Woche zu jung für eine Prognose")
    }

    static func formatting() {
        check(countdown(to: after(75), now: now) == "1:15 h", "Countdown 1:15 h")
        check(countdown(to: after(4.2), now: now) == "0:05 h", "Countdown rundet auf")
        check(countdown(to: after(3 * 24 * 60 + 5), now: now) == "3 T", "Countdown in Tagen")
        check(countdown(to: after(-1), now: now) == nil, "abgelaufen: kein Countdown")
        check(TokenStatistics.displayName("claude-opus-4-8") == "Opus 4.8", "Modellname")
        check(TokenStatistics.displayName("claude-haiku-4-5-20251001") == "Haiku 4.5", "Modellname ohne Datum")
    }

    static func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    static func entry(_ id: String, _ day: String, _ tokens: Int, project: String = "app", device: String? = nil) -> TokenStatistics.Entry {
        .init(id: id, date: date(day), model: "Opus 5.6", project: project, device: device ?? CloudSync.ownName,
              deviceID: device ?? CloudSync.ownID, tokens: tokens, cost: Double(tokens) / 1000)
    }

    static func forecastWarning() {
        var planner = NotificationPlanner()
        func send(_ percent: Double, _ reset: Double, full: Double?, _ levels: Set<Int> = [75]) -> [NotificationPlanner.Message] {
            planner.messages(for: snapshot(session(percent, resetIn: reset)), thresholds: levels, announceReset: true,
                             fullAt: full.map { ["five_hour": after($0)] } ?? [:])
        }
        check(send(10, 200, full: 60).isEmpty && send(12, 200, full: 60).isEmpty, "Tempo: unter 25 % noch keine Warnung")
        check(send(30, 200, full: 60).isEmpty, "Tempo: erste Prognose wartet ab")
        check(send(31, 200, full: nil).isEmpty && send(32, 200, full: 60).isEmpty, "Tempo: Unterbrechung zählt neu")
        check(send(33, 200, full: 60).map(\.id) == ["five_hour-prognose"], "Tempo: zweite Prognose meldet")
        check(send(40, 200, full: 60).isEmpty, "Tempo: meldet nur einmal")
        check(send(5, 500, full: nil).isEmpty, "Tempo: kein 'wieder frei' ohne erreichte Schwelle")
        _ = send(70, 500, full: 60)
        let both = send(76, 500, full: 60)
        check(both.map(\.id) == ["five_hour-75"] && both[0].body.contains("Bei diesem Tempo"), "Tempo und Schwelle in einer Mitteilung")
        let old = #"{"marks":{"five_hour":{"percent":80,"warnedLevel":75}}}"#
        check((try? JSONDecoder().decode(NotificationPlanner.self, from: Data(old.utf8))) != nil, "Zustand aus Version 1.2 lesbar")
    }

    static func longTerm() {
        func record(_ day: String, _ tokens: Int, _ project: String = "app") -> DayRecord {
            DayRecord(day: day, model: "Opus 5.6", project: project, tokens: tokens, cost: Double(tokens) / 1000)
        }
        let stored = [record("2026-11-01", 500), record("2026-11-02", 300)]
        check(DayArchive.merge(stored, [record("2026-11-01", 100), record("2026-11-02", 400), record("2026-11-03", 5)]).map(\.tokens)
              == [500, 400, 5], "Archiv: gelöschte Protokolle verkleinern keinen Tag")
        check(DayArchive.merge([], stored) == stored, "Archiv: erster Start")
        let sums = DayArchive.records(from: [entry("a", "2026-12-27 00:05", 10), entry("b", "2026-12-27 23:55", 20), entry("c", "2026-12-28 00:05", 40)])
        check(sums.map(\.day) == ["2026-12-27", "2026-12-28"] && sums.map(\.tokens) == [30, 40], "Archiv: Tagesgrenze")
        check(DayArchive.date(of: "2026-12-27") == date("2026-12-27 00:00"), "Archiv: Datum lesbar")

        func archive(_ records: [DayRecord], since: String = "2026-01-01") -> Archive {
            Archive(completeSince: since, updated: "2026-12-27", days: records)
        }
        func make(_ records: [DayRecord], since: String = "2026-01-01") -> LongTerm { LongTerm(own: archive(records, since: since), others: [], entries: [], now: date("2026-12-27 12:00")) }
        let two = make([record("2026-11-01", 100), record("2026-11-26", 100), record("2026-11-28", 900), record("2026-12-05", 240), record("2026-12-27", 999)])
        check(two.comparison(now: date("2026-12-27 12:00")) == "Dezember bisher: 20 % mehr als im gleichen Zeitraum im November.", "Vergleich: gleicher Zeitraum")
        check(two.comparison(now: date("2027-01-01 09:00")) == "Dezember: 13 % mehr als im November.", "Vergleich: am Ersten volle Monate")
        let gaps = make([record("2026-11-02", 5), record("2026-12-05", 9), record("2027-01-02", 18)], since: "2026-11-28")
        check(gaps.comparison(now: date("2026-12-27 12:00")) == nil, "Vergleich: nicht mit lückenhaftem Monat")
        check(gaps.coverageNote(now: date("2026-12-27 12:00"))?.contains("28. November 2026") == true, "Hinweis auf Lücken")
        check(gaps.comparison(now: date("2027-01-10 12:00")) == "Januar bisher: 100 % mehr als im gleichen Zeitraum im Dezember.", "Vergleich: ab dem ersten vollständigen Monat")
        check(two.coverageNote(now: date("2026-12-27 12:00")) == nil, "kein Hinweis bei vollständigen Daten")
        let start = DayArchive.next(nil, stored, now: date("2026-12-27 12:00"))
        check(start.completeSince == "2026-11-28" && start.days == stored, "Archiv: beim ersten Start 29 Tage vollständig")
        check(DayArchive.next(start, [], now: date("2027-01-20 12:00")).completeSince == "2026-11-28", "Archiv: kurze Pause schadet nicht")
        check(DayArchive.next(start, [], now: date("2027-03-01 12:00")).completeSince == "2027-01-31", "Archiv: lange Pause wird erkannt")
        // Der 30. März hat keinen passenden Tag im Februar.
        let march = make([record("2027-01-01", 1), record("2027-02-28", 100), record("2027-03-10", 50)])
        check(march.comparison(now: date("2027-03-31 12:00")) == "März bisher: 50 % weniger als im gleichen Zeitraum im Februar.", "Vergleich: kurzer Februar")
        check(two.months(now: date("2026-12-27 12:00")).map(\.tokens) == [1100, 1239], "Monatssummen")
        check(two.months(now: date("2027-02-10 12:00")).map(\.tokens) == [1100, 1239, 0, 0], "leere Monate bleiben sichtbar")
        check(make([]).months(now: date("2026-12-27 12:00")).count == 1 && make([]).comparison(now: date("2026-12-27 12:00")) == nil, "ohne Daten kein Absturz")

        // Anderer Mac: neue Tage aus Einzelantworten, alte aus Tagessummen, kopierte Zeilen nur einmal.
        let now = date("2026-12-27 12:00")
        let device = CloudSync.Device(id: "B", name: "Mac B", updated: now)
        let file = CloudSync.File(version: 1, device: device, records: [],
                                  days: [record("2026-10-01", 70), record("2026-10-02", 30), record("2026-12-20", 1000)])
        let shared = LongTerm(own: archive([record("2026-10-01", 70), record("2026-12-20", 10)]), others: [file],
                              entries: [entry("x", "2026-12-20 10:00", 600, device: "B")], now: now)
        check(shared.rows.reduce(0) { $0 + $1.tokens } == 70 + 10 + 30 + 600, "zwei Macs ohne Doppelzählung")
        let oldFile = Data(#"{"version":1,"device":{"id":"B","name":"B","updated":0},"records":[]}"#.utf8)
        check((try? JSONDecoder().decode(CloudSync.File.self, from: oldFile))?.days == nil, "Datei aus Version 1.2 lesbar")

        let table = make([record("2026-12-01", 1500, "a;b \"c\""), record("2026-12-02", 2, "ü")])
        let german = table.csv(decimalSeparator: ",").components(separatedBy: "\r\n")
        check(german[0] == "\u{FEFF}Datum;Mac;Projekt;Modell;Tokens;Gegenwert in Dollar", "CSV: Kopfzeile")
        check(german[1].hasSuffix(";\"a;b \"\"c\"\"\";Opus 5.6;1500;1,5000"), "CSV: Sonderzeichen und Dezimalkomma")
        check(table.csv(decimalSeparator: ".").contains(",ü,Opus 5.6,2,0.0020"), "CSV: englisches Format")
    }

    static func weeklyReview() {
        // Der 27. Dezember 2026 ist ein Sonntag.
        let sunday = date("2026-12-27 18:00")
        check(WeeklyReview.due(now: date("2026-12-27 17:59"), last: date("2026-12-20 18:00")) == nil, "Rückblick: nicht vor 18 Uhr")
        check(WeeklyReview.due(now: date("2026-12-27 18:00"), last: date("2026-12-20 18:00")) == sunday, "Rückblick: um 18 Uhr fällig")
        check(WeeklyReview.due(now: date("2026-12-28 20:00"), last: date("2026-12-20 18:00")) == sunday, "Rückblick: am Montag nachholen")
        check(WeeklyReview.due(now: date("2026-12-27 19:00"), last: sunday) == nil, "Rückblick: nur einmal")
        check(WeeklyReview.due(now: date("2026-12-30 12:00"), last: nil) == nil, "Rückblick: Mittwoch zu spät")
        let entries = [entry("1", "2026-12-15 10:00", 1000), entry("2", "2026-12-20 23:00", 9000), entry("3", "2026-12-21 00:01", 500),
                       entry("4", "2026-12-25 10:00", 700, project: "web"), entry("5", "2026-12-27 17:00", 300)]
        check(WeeklyReview.message(entries: entries, scheduled: sunday, now: sunday)?.body
              == "1500 Tokens, 50 % mehr als in der Woche davor. Top-Projekt: app. Aktivster Tag: Freitag."
              || WeeklyReview.message(entries: entries, scheduled: sunday, now: sunday)?.body
              == "1,5 Tsd. Tokens, 50 % mehr als in der Woche davor. Top-Projekt: app. Aktivster Tag: Freitag.", "Rückblick: Inhalt")
        check(WeeklyReview.message(entries: [entries[0]], scheduled: sunday, now: sunday) == nil, "Rückblick: ohne Nutzung still")
    }

    static func updates() {
        check(UpdateCheck.isNewer("1.10", than: "1.9") && UpdateCheck.isNewer("2.0", than: "1.99.9") && UpdateCheck.isNewer("1.3.1", than: "1.3"), "neuere Version erkannt")
        check(!UpdateCheck.isNewer("1.3", than: "1.3") && !UpdateCheck.isNewer("1.3.0", than: "1.3") && !UpdateCheck.isNewer("1.2", than: "1.3"), "gleiche und ältere nicht")
        check(UpdateCheck.version(in: Data(#"{"tag_name":"v1.4"}"#.utf8)) == "1.4", "Version aus GitHub-Antwort")
        check(UpdateCheck.version(in: Data(#"{"tag_name":"v1.4 <b>"}"#.utf8)) == nil && UpdateCheck.version(in: Data("x".utf8)) == nil, "ungültige Antwort verworfen")
        let usage: [String: Any] = ["input_tokens": 50_000, "output_tokens": 15_000]
        check(abs(UsageWeight.cost(model: "claude-opus-5-6", usage: usage) - 0.5) < 1e-9, "Preis: Rechenbeispiel aus der Anthropic-Doku")
        check(abs(UsageWeight.cost(model: "claude-opus-4-1-20250805", usage: usage) - 1.875) < 1e-9, "Preis: Opus 4.1")
    }

    static func english() {
        check(changeText(340, comparedTo: 100) == "3,4-mal so viel wie" && changeText(5, comparedTo: 0) == nil, "Vergleichstext")
        Language.current = .english
        check(session(50, resetIn: 10).title == "Current session (5 h)" && percentText(56.4) == "56%", "Englisch: Titel und Prozent")
        check(countdown(to: after(3 * 24 * 60 + 5), now: now) == "3 d" && changeText(80, comparedTo: 100) == "20% less than", "Englisch: Texte")
        check(dollars(1234) == "$1,234" && projectTitle(noProject) == "No project", "Englisch: Dollar und Projekt")
        Language.current = .german
        check(dollars(1234) == "1.234 $" && dollars(1.5) == "1,50 $", "Deutsch: Dollar")
    }

    /// Eigene Einstellungen des Testprogramms, nicht die der App.
    @MainActor
    static func languageChoice() {
        let defaults = UserDefaults.standard
        func reset() { ["language", "notificationMarks"].forEach(defaults.removeObject) }
        reset()
        check(Settings().language == .system, "Neue Installation folgt der Systemsprache")
        defaults.set(Data(), forKey: "notificationMarks")
        check(Settings().language == .system, "... auch beim zweiten Start")
        reset()
        defaults.set(Data(), forKey: "notificationMarks")
        check(Settings().language == .german, "Update von 1.2 bleibt deutsch")
        reset()
    }
}
