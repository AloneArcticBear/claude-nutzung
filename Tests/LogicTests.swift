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
        UsageWindow(id: "five_hour", title: "Sitzung", percent: percent, resetsAt: after(minutes))
    }
    static func snapshot(_ window: UsageWindow) -> UsageSnapshot {
        UsageSnapshot(plan: "pro", windows: [window], fetchedAt: now)
    }

    static func main() {
        notifications()
        forecast()
        formatting()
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
            UsageWindow(id: "seven_day", title: "Woche", percent: percent, resetsAt: after(resetInDays * day))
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
}
