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
        leftover()
        sessionLine()
        internetTime()
        wrongClock()
        syncFolders()
        grantedReset()
        languages()
        MainActor.assumeIsolated { languageChoice(); ownIdeas() }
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
        var blocked = NotificationPlanner()
        func both(_ session: Double, _ reset: Double, week: Double) -> [String] {
            let windows = [Self.session(session, resetIn: reset), UsageWindow(id: "seven_day", percent: week, resetsAt: after(5000))]
            return blocked.messages(for: UsageSnapshot(plan: "pro", windows: windows, fetchedAt: now), thresholds: [75], announceReset: true).map(\.id)
        }
        check(both(80, 100, week: 100).count == 2 && both(0, 400, week: 100) == [], "nicht als frei melden, solange die Woche voll ist")
        check(both(80, 400, week: 60) == ["five_hour-75", "seven_day-frei"] && both(0, 700, week: 60) == ["five_hour-frei"], "... sonst wie gewohnt")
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
        let late = [TokenStatistics.Entry(id: "z", date: after(15.5 * 60), model: "m", project: "p", device: "d", tokens: 1, cost: 0)]
        func day(_ zone: String?) -> String? { DayArchive.records(from: late, zone: zone).first?.day }
        check(day("Europe/London") == "2027-01-15" && day("Europe/Berlin") == "2027-01-16", "Archiv: Tag gilt in der gespeicherten Zeitzone")
        for zone in ["Asia/Tokyo", "America/New_York", "Europe/London"] {
            setenv("TZ", zone, 1)
            NSTimeZone.resetSystemTimeZone()
            let midnight = Calendar.current.startOfDay(for: after(15.5 * 60))
            check(Calendar.current.timeZone.identifier == zone && day("Europe/Berlin") == "2027-01-16" && day(nil) == DayArchive.name(of: midnight)
                    && DayArchive.date(of: DayArchive.name(of: midnight)) == midnight, "Archiv: Reise nach \(zone) verschiebt keinen Tag")
        }
        unsetenv("TZ")
        NSTimeZone.resetSystemTimeZone()
        let first = DayArchive.next(nil, stored, now: now, zone: "Europe/Berlin")
        check(first.timeZone == "Europe/Berlin" && (try? JSONDecoder().decode(Archive.self, from: Data(#"{"completeSince":"a","updated":"b","days":[]}"#.utf8))) != nil, "Archiv: Zeitzone gespeichert, alte Datei lesbar")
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
        let lines = Forecast.fullAt(after(47)).lines(now: now)
        check(lines.count == 4 && lines[0].hasPrefix("Bei diesem Tempo ") && lines[0].hasSuffix(" voll · noch 47 Min.") && lines[3].hasPrefix("Voll ")
                && lines[3].hasSuffix(" · noch 47 Min."), "Restzeit bis zum vollen Limit")
        check(Forecast.fullAt(after(-1)).lines(now: now).allSatisfy { !$0.contains("noch") } && Forecast.reached.lines(now: now) == ["Limit erreicht"],
              "Keine Restzeit, wenn das Limit voll oder der Zeitpunkt vorbei ist")
        check(remainingTime(until: after(47), now: now) == "47 Min." && remainingTime(until: after(106.2), now: now) == "1 Std., 47 Min."
                && remainingTime(until: after(120), now: now) == "2 Std." && remainingTime(until: after(0), now: now) == nil, "Restzeit in Stunden und Minuten")
        check(remainingTime(until: after(5 * 1440 + 18 * 60 + 40), now: now)?.contains("18 Std.") == true && remainingTime(until: after(5 * 1440 + 18 * 60 + 40), now: now)?.contains("Min.") == false, "Restzeit ab einem Tag ohne Minuten")
        Language.current = .english
        check(session(50, resetIn: 10).title == "Current session (5 h)" && percentText(56.4) == "56%", "Englisch: Titel und Prozent")
        check(countdown(to: after(3 * 24 * 60 + 5), now: now) == "3 d" && changeText(80, comparedTo: 100) == "20% less than", "Englisch: Texte")
        check(dollars(1234) == "$1,234" && projectTitle(noProject) == "No project", "Englisch: Dollar und Projekt")
        Language.current = .german
        check(dollars(1234) == "1.234 $" && dollars(1.5) == "1,50 $", "Deutsch: Dollar")
    }

    @MainActor
    static func ownIdeas() {
        UserDefaults.standard.removeObject(forKey: "ideas")
        let settings = Settings()
        check(settings.ideas.count == 6 && !settings.hasOwnIdeas, "Aufträge: anfangs die mitgelieferten")
        settings.ideas[0].title = "Eigener"
        let id = settings.addIdea()
        settings.ideas[settings.ideas.count - 1].prompt = "Mach was"
        settings.ideas.removeAll { $0.id == 1 }
        let again = Settings()
        check(again.ideas == settings.ideas && again.ideas.count == 6 && again.ideas[0].title == "Eigener" && again.ideas.last?.id == id && again.ideas.last?.prompt == "Mach was", "Aufträge: Änderungen überstehen einen Neustart")
        check(Set(again.ideas.map(\.id)).count == 6 && again.addIdea() == id + 1, "Aufträge: Nummern bleiben eindeutig")
        again.ideas = []
        check(Settings().ideas.isEmpty, "Aufträge: alle löschbar")
        again.resetIdeas()
        check(Settings().ideas == Leftover.ideas && !Settings().hasOwnIdeas, "Aufträge: Zurücksetzen")
        settings.ideas = Leftover.ideas
        check(!settings.hasOwnIdeas, "Aufträge: ohne Änderung folgen sie der Sprache")
        settings.resetIdeas()
    }

    /// Anthropic setzt Limits manchmal außer der Reihe zurück. Die Reset-Zeit kann dabei gleich bleiben.
    static func grantedReset() {
        func week(_ percent: Double, hours: Double?) -> UsageWindow {
            UsageWindow(id: "seven_day", percent: percent, resetsAt: hours.map { after($0 * 60) })
        }
        for (name, reset) in [("gleiche Reset-Zeit", 60.0), ("spätere Reset-Zeit", 300), ("frühere Reset-Zeit", 20), ("ohne Reset-Zeit", nil)] as [(String, Double?)] {
            var planner = NotificationPlanner()
            func send(_ percent: Double, _ minutes: Double?) -> [String] {
                let window = UsageWindow(id: "five_hour", percent: percent, resetsAt: minutes.map(after))
                return planner.messages(for: snapshot(window), thresholds: [75, 90], announceReset: true).map(\.id)
            }
            _ = send(92, 60)
            check(send(0, reset) == ["five_hour-frei"], "Sonder-Reset, \(name): meldet wieder frei")
            check(send(2, reset) == [] && send(76, reset) == ["five_hour-75"], "Sonder-Reset, \(name): warnt danach neu")
        }
        var steady = NotificationPlanner()
        func small(_ percent: Double) -> [String] { steady.messages(for: snapshot(session(percent, resetIn: 60)), thresholds: [75], announceReset: true).map(\.id) }
        check(small(77) == ["five_hour-75"] && small(74) == [] && small(76) == [], "Kleine Korrektur nach unten ist kein Reset")

        // Nach vier Tagen von 80 auf 0 zurückgesetzt, seitdem in einem Tag 30 % verbraucht. Zwei Tage bleiben.
        func point(_ hours: Double, _ percent: Double) -> HistoryPoint { HistoryPoint(date: after(hours * 60), session: 0, week: percent) }
        let history = (0...96).map { point(Double($0) - 120, Double($0) / 1.2) } + (1...24).map { point(Double($0) - 24, Double($0) * 1.25) }
        check(Forecast.make(for: week(30, hours: 48), history: history, now: now) == .lastsUntilReset, "Sonder-Reset: 30 % am Tag reichen noch zwei Tage")
        let fast = history.map { HistoryPoint(date: $0.date, session: 0, week: $0.date > after(-24 * 60) ? ($0.week ?? 0) * 2 : $0.week) }
        if case .fullAt(let date)? = Forecast.make(for: week(60, hours: 48), history: fast, now: now) {
            check(abs(date.timeIntervalSince(after(16 * 60))) < 2 * 3600, "Sonder-Reset: Wochenprognose zählt ab dem Reset")
        } else { check(false, "Sonder-Reset: Wochenprognose zählt ab dem Reset") }
        func advice(_ percent: Double, _ hours: Double?, _ history: [HistoryPoint]) -> Leftover.Advice? {
            Leftover.advice(for: UsageSnapshot(plan: "pro", windows: [week(percent, hours: hours)], fetchedAt: now), history: history, now: now)
        }
        check(advice(33, 48, history) == .notNeeded, "Sonder-Reset: Empfehlung zählt ab dem Reset")
        let justNow = history.prefix(97).map { HistoryPoint(date: $0.date.addingTimeInterval(23 * 3600), session: 0, week: $0.week) } + [point(0, 0)]
        if case .now(let unused)? = advice(0, 20, justNow) { check(unused == 100, "Sonder-Reset kurz vor Wochenende: lohnt sich jetzt") }
        else { check(false, "Sonder-Reset kurz vor Wochenende: lohnt sich jetzt") }
        check(advice(0, 100, justNow) == .tooEarly && advice(0, nil, justNow) == nil, "Sonder-Reset früh in der Woche: noch keine Empfehlung")
        // Schlief der Mac über den normalen Wochen-Reset, ist das kein Sonder-Reset.
        let asleep = [point(-60, 80), point(-1, 40), point(0, 40)]
        check(Forecast.make(for: week(40, hours: 120), history: asleep, now: now) == Forecast.make(for: week(40, hours: 120), history: [], now: now), "Normaler Wochen-Reset ändert die Prognose nicht")
    }

    static func syncFolders() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("claude-nutzung-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let drive = root.appendingPathComponent("Drive")
        try? fm.createDirectory(at: drive, withIntermediateDirectories: true)
        let inner = drive.appendingPathComponent("Claude Nutzung")
        check((try? CloudSync.folder(drive.path))?.path == inner.path, "Abgleich: Unterordner im gewählten Ordner")
        check((try? CloudSync.prepare(drive.path)) != nil && (try? fm.contentsOfDirectory(atPath: inner.path)) == [], "Abgleich: Ordner beschreibbar, nichts bleibt liegen")
        check((try? CloudSync.folder(inner.path))?.path == inner.path, "Abgleich: Unterordner direkt gewählt")
        let missing = root.appendingPathComponent("Weg").path
        check((try? CloudSync.prepare(missing)) == nil && !fm.fileExists(atPath: missing), "Abgleich: fehlendes Laufwerk wird nicht angelegt")
        check(CloudSync.displayName("/Users/a/Library/CloudStorage/GoogleDrive-a@b.c/Meine Ablage") == "Google Drive, Meine Ablage"
                && CloudSync.displayName("/Users/a/Library/CloudStorage/Dropbox") == "Dropbox"
                && CloudSync.displayName("/Volumes/NAS") == "NAS" && CloudSync.displayName("") == "iCloud Drive", "Abgleich: kurzer Name ohne E-Mail-Adresse")
    }

    static func wrongClock() {
        // 60 bis 180 Minuten nach "now" ging der Mac zwei Stunden nach, danach wieder richtig.
        var log = ClockLog()
        check(!log.record(0.02, now: after(0)) && !log.record(-20, now: after(60)) && log.spans.count == 1, "Uhr: kleine Abweichung zählt als richtig")
        check(log.record(-7200, now: after(60.2)) && !log.record(-7201, now: after(180)) && log.record(0, now: after(180.2)) && log.spans.count == 3,
              "Uhr: Verstellen erkannt")
        check(log.corrected(after(30), after: nil) == after(30), "Uhr: Zeitstempel davor bleibt")
        check(log.corrected(after(-30), after: after(55)) == after(90), "Uhr: Zeitstempel nach dem Zurückstellen verschoben")
        check(log.corrected(after(-30), after: after(-31)) == after(-30), "Uhr: gleiche Uhrzeit vor dem Verstellen bleibt")
        check(log.corrected(after(200), after: after(170)) == after(200), "Uhr: danach wieder unverändert")
        check(log.corrected(after(-14_400), after: after(100)) == after(-14_400), "Uhr: ältere Kopien bleiben")
        check(ClockLog().corrected(after(5), after: nil) == after(5), "Uhr: ohne Beobachtung unverändert")
        var fast = ClockLog(spans: [.init(from: after(0), until: after(60), deviation: 10_800)])
        check(fast.corrected(after(210), after: nil) == after(30), "Uhr: vorgehende Uhr korrigiert")
        check(fast.record(0, now: after(60 * 24 * 60)) && fast.spans.count == 1, "Uhr: alte Zeiträume entfallen")

        func record(_ day: String, _ tokens: Int) -> DayRecord { DayRecord(day: day, model: "Opus", project: "a", tokens: tokens, cost: 0) }
        let zone = "UTC", day = { DayArchive.name(of: $0, zone: zone) }
        let noon = Date(timeIntervalSince1970: 1_800_014_400 - 1_800_014_400.truncatingRemainder(dividingBy: 86_400))
        let clock = ClockLog(spans: [.init(from: noon, until: noon.addingTimeInterval(3600), deviation: -7200)])
        let (old, new) = (day(noon.addingTimeInterval(-7200)), day(noon))
        let stored = DayArchive.next(nil, [record(old, 100)], now: noon, zone: zone)
        let fixed = DayArchive.next(stored, [record(old, 60), record(new, 40)], now: noon.addingTimeInterval(7200), zone: zone, clock: clock)
        check(old != new && fixed.days == [record(old, 60), record(new, 40)], "Archiv: Tage mit falscher Uhr neu gezählt")
        check(DayArchive.next(fixed, [], now: noon.addingTimeInterval(9000), zone: zone, clock: clock).days == fixed.days, "Archiv: nur einmal neu gezählt")
    }

    static func internetTime() {
        let request = NTP.request()
        func answer(_ change: (inout [UInt8]) -> Void = { _ in }) -> Data {
            var bytes = [UInt8](repeating: 0, count: 48)
            (bytes[0], bytes[1]) = (0x24, 1)
            bytes.replaceSubrange(24..<32, with: request[40..<48])
            for start in [32, 40] {
                let value = UInt32(1_800_000_000 + 2_208_988_800 - 4_294_967_296 * (1_800_000_000 + 2_208_988_800 >= 4_294_967_296 ? 1 : 0))
                bytes.replaceSubrange(start..<start + 4, with: withUnsafeBytes(of: value.bigEndian, Array.init))
            }
            change(&bytes)
            return Data(bytes)
        }
        let time = NTP.time(in: answer(), request: request, roundTrip: 0.2)
        check(time.map { abs($0.timeIntervalSince(now) - 0.1) < 0.001 } ?? false, "Internetzeit: halbe Laufzeit eingerechnet")
        check(NTP.time(in: answer { $0[24] ^= 1 }, request: request, roundTrip: 0.2) == nil && NTP.time(in: answer { $0[1] = 0 }, request: request, roundTrip: 0.2) == nil
                && NTP.time(in: answer { $0[0] = 0xE4 }, request: request, roundTrip: 0.2) == nil && NTP.time(in: Data(count: 20), request: request, roundTrip: 0.2) == nil
                && NTP.time(in: answer(), request: request, roundTrip: 9) == nil, "Internetzeit: fremde, ungültige und verspätete Antworten verworfen")
        check(abs(NetworkClock.now.timeIntervalSinceNow) < 0.01 && NetworkClock.macDeviation == nil, "Internetzeit: ohne Abgleich gilt die Mac-Uhr")
        NetworkClock.set(Date().addingTimeInterval(7200))
        usleep(50_000)
        check(abs(NetworkClock.now.timeIntervalSinceNow - 7200) < 0.01 && abs((NetworkClock.macDeviation ?? 0) + 7200) < 0.01, "Internetzeit: läuft nach dem Abgleich weiter")
        NetworkClock.isEnabled = false
        check(abs(NetworkClock.now.timeIntervalSinceNow) < 0.01, "Internetzeit: abschaltbar")
        NetworkClock.isEnabled = true
        NetworkClock.set(nil)
    }

    static func sessionLine() {
        // 30 Tage im Minutentakt: Sitzungen von 5 Stunden, die bis 90 % steigen, mit einer Lücke von 2 Stunden.
        let points = (0..<43_200).filter { !(20_000..<20_120).contains($0) }.map { minute in
            HistoryPoint(date: after(Double(minute - 43_200)), session: Double(minute % 300) * 0.3, week: nil)
        }
        for hours in LinePoint.spans {
            let line = LinePoint.make(points, hours: hours, now: now)
            check(!line.isEmpty && line.count <= 1300 && zip(line, line.dropFirst()).allSatisfy { $0.date < $1.date }
                    && line.allSatisfy { $0.date > after(Double(-hours * 60)) }, "Verlauf \(hours) h: \(line.count) Punkte in Reihenfolge")
            let peaks = zip(line, line.dropFirst()).filter { $1.percent < $0.percent }.map(\.0.percent)
            check(peaks.count >= hours / 5 - 1 && peaks.allSatisfy { $0 > 89 || hours == 720 && $0 > 5 }, "Verlauf \(hours) h: Resets und Höchstwerte bleiben")
        }
        check(Set(LinePoint.make(points, hours: 720, now: now).map(\.segment)) == [0, 1], "Verlauf: Lücke trennt die Linie")
        let peaks = LinePoint.dailyPeaks(points, days: 30, now: now)
        check(peaks.count == 30 && peaks.dropLast().allSatisfy { $0.percent > 89 } && peaks.last?.date == Calendar.current.startOfDay(for: now), "Verlauf 30 Tage: Höchststand je Tag")
        check(LinePoint.make([], hours: 24, now: now).isEmpty, "Verlauf: ohne Daten leer")
    }

    static func leftover() {
        func week(_ percent: Double, hours: Double) -> UsageWindow {
            UsageWindow(id: "seven_day", percent: percent, resetsAt: after(hours * 60))
        }
        var planner = NotificationPlanner()
        func send(_ windows: [UsageWindow], _ reminders: NotificationPlanner.Reminders) -> [String] {
            planner.messages(for: UsageSnapshot(plan: "pro", windows: windows, fetchedAt: now), thresholds: [], announceReset: false,
                             reminders: reminders).map(\.id)
        }
        let weekly = NotificationPlanner.Reminders(week: true), both = NotificationPlanner.Reminders(week: true, session: true)
        check(send([week(40, hours: 60)], weekly) == [], "Restlimit: drei Tage vorher noch still")
        check(send([week(40, hours: 40)], NotificationPlanner.Reminders()) == [], "Restlimit: abschaltbar")
        check(send([week(40, hours: 40)], NotificationPlanner.Reminders(week: true, fillsUp: ["seven_day"])) == [], "Restlimit: still, wenn die Woche ohnehin voll wird")
        check(send([week(40, hours: 40)], weekly) == ["seven_day-rest"], "Restlimit: Erinnerung vor dem Wochenende")
        check(send([week(45, hours: 30)], weekly) == [], "Restlimit: nur einmal je Woche")
        check(send([week(85, hours: 190)], weekly) == [] && send([week(85, hours: 40)], weekly) == [], "Restlimit: bei wenig Rest still")
        check(send([week(10, hours: 360)], weekly) == [] && send([week(50, hours: 320)], weekly) == [], "Restlimit: neue Woche, noch zu früh")
        check(send([session(40, resetIn: 50)], weekly) == [], "Restlimit: Sitzung nur auf Wunsch")
        check(send([week(95, hours: 100), session(40, resetIn: 50)], both) == [], "Restlimit: Sitzung still, wenn die Woche fast voll ist")
        check(send([week(50, hours: 100), session(40, resetIn: 50)], both) == ["five_hour-rest"], "Restlimit: Erinnerung vor dem Sitzungs-Reset")
        let old = try? JSONDecoder().decode(NotificationPlanner.self, from: Data(#"{"marks":{}}"#.utf8))
        check(old != nil, "Zustand aus älteren Versionen bleibt lesbar")

        func point(_ session: Double, _ week: Double) -> HistoryPoint { HistoryPoint(date: now, session: session, week: week) }
        let history = [point(0, 0), point(50, 7), point(5, 7), point(55, 14)]
        check(Leftover.fullSessions(weekPercent: 30, history: history) == 5, "Restlimit reicht für fünf volle Sitzungen")
        check(Leftover.fullSessions(weekPercent: 30, history: Array(history.prefix(2))) == 5, "... gleiches Ergebnis ohne den Reset dazwischen")
        check(Leftover.fullSessions(weekPercent: 30, history: [point(0, 0), point(20, 3)]) == nil, "... mit wenig Verlauf keine Angabe")
        func advice(_ percent: Double, hours: Double, session: Double = 0, _ history: [HistoryPoint] = history) -> Leftover.Advice? {
            Leftover.advice(for: UsageSnapshot(plan: "pro", windows: [week(percent, hours: hours), Self.session(session, resetIn: 60)], fetchedAt: now),
                            history: history, now: now)
        }
        check(advice(5, hours: 150) == .tooEarly && advice(20, hours: 84) != .tooEarly, "Empfehlung: am ersten Tag noch keine")
        check(advice(50, hours: 84) == .notNeeded && advice(46, hours: 84) == .notNeeded && advice(100, hours: 20) == .notNeeded, "Empfehlung: nicht nötig, wenn die Woche fast voll wird")
        // 30 % in der halben Woche lassen 40 % übrig. Bei 14 % je Sitzung und drei am Tag dauert das einen Tag.
        if case .later(let start, let unused)? = advice(30, hours: 84) {
            let lead = after(84 * 60).timeIntervalSince(start) / 3600
            check(abs(unused - 40) < 0.01 && lead > 0 && lead < 48 && Calendar.current.component(.hour, from: start) == 9, "Empfehlung: späterer Beginn, passend zum Rest")
        } else { check(false, "Empfehlung: späterer Beginn") }
        if case .now(let unused)? = advice(30, hours: 8) { check(unused > 65, "Empfehlung: jetzt, kurz vor dem Reset") } else { check(false, "Empfehlung: jetzt") }
        if case .afterSession(let date, _)? = advice(30, hours: 8, session: 95) { check(date == after(60), "Empfehlung: volle Sitzung erst abwarten") } else { check(false, "Empfehlung: volle Sitzung") }
        if case .later? = advice(30, hours: 84, []) { check(true, "Empfehlung: auch ohne Verlauf") } else { check(false, "Empfehlung: ohne Verlauf") }
        check(send([week(3, hours: 700)], weekly) == [] && send([week(72, hours: 40)], weekly) == [], "Restlimit: still, wenn die Empfehlung abrät")
        check(Set(Leftover.ideas.map(\.prompt)).count == 6, "Sechs verschiedene Aufträge")
    }

    static func languages() {
        check(Phrase("a \(1) b \(2)").format == "a %1 b %2" && Phrase("a \(1) b \(2)").text(in: "%2 vor %1, 5 % %9") == "2 vor 1, 5 % %9", "Platzhalter dürfen die Stelle wechseln")
        Language.current = .spanish
        check(tr("gibt es nicht", "not translated \(3)") == "not translated 3", "Fehlende Übersetzung erscheint auf Englisch")
        for language in Language.allCases where ![.system, .german, .english].contains(language) {
            Language.current = language
            let title = session(50, resetIn: 10).title
            check(title != "Current session (5 h)" && !title.isEmpty, "\(language.title): \(title), \(percentText(56)), \(compact(8_420_000)), \(dollars(1234)), \(changeText(80, comparedTo: 100) ?? "")")
            check(appLocale.identifier.hasPrefix(language.code) && Set(Leftover.ideas.map(\.prompt)).count == 6, "\(language.title): Format und Aufträge")
        }
        Language.current = .german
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
        let older = ["warnEnabled", "announceReset"], newer = ["warnForecast", "weeklyReview", "remindWeek"]
        func active() -> [Bool] { let it = Settings(); return [it.warnForecast, it.weeklyReview, it.remindWeek] }
        (older + newer).forEach(defaults.removeObject)
        check(active() == [true, true, true], "Neue Installation: Mitteilungen an")
        older.forEach { defaults.set(false, forKey: $0) }
        check(active() == [true, true, true], "... spätere Änderungen an alten Schaltern ändern das nicht")
        newer.forEach(defaults.removeObject)
        check(active() == [false, false, false] && !Settings().wantsNotifications, "Update schaltet abgeschaltete Mitteilungen nicht wieder ein")
        (older + newer).forEach(defaults.removeObject)
    }
}
