//claude
import Foundation
import UserNotifications

/// Entscheidet, welche Mitteilungen fällig sind. Jede Schwelle meldet sich pro Zeitfenster nur einmal.
struct NotificationPlanner: Codable, Equatable {
    struct Mark: Codable, Equatable {
        var reset: Date?
        var percent: Double
        var warnedLevel: Int
        /// Wie oft hintereinander die Prognose "vor dem Reset voll" ergab.
        var forecastHits: Int?
        var forecastWarned: Bool?
        var reminded: Bool?
    }

    struct Message: Equatable {
        let id: String
        let title: String
        let body: String
    }

    /// Erinnerungen an übriges Limit, bevor es verfällt.
    struct Reminders {
        var week = false
        var session = false
        var fullSessions: Int?
        /// Seit wann der Wochenverbrauch zählt, falls nicht seit Wochenbeginn.
        var weekStart: Date?
        /// Limits, die beim aktuellen Tempo ohnehin voll werden.
        var fillsUp: Set<String> = []
    }

    private(set) var marks: [String: Mark] = [:]

    /// Darunter ist die Hochrechnung noch zu wacklig für eine Warnung.
    private static let forecastMinimum = 25.0

    /// "fullAt" enthält je Limit den Zeitpunkt, zu dem es laut Prognose vor dem Reset voll wäre.
    mutating func messages(for snapshot: UsageSnapshot, thresholds: Set<Int>, announceReset: Bool,
                           fullAt: [String: Date] = [:], reminders: Reminders = Reminders()) -> [Message] {
        var result: [Message] = []
        // Solange Sitzung oder Woche voll sind, geht gar nichts.
        let isBlocked = snapshot.windows.contains { ["five_hour", "seven_day"].contains($0.id) && $0.percent >= 100 }
        for window in snapshot.windows where window.id != "extra_usage" {
            let old = marks[window.id]
            var mark = Mark(reset: window.resetsAt, percent: window.percent, warnedLevel: old?.warnedLevel ?? 0,
                            forecastHits: old?.forecastHits, forecastWarned: old?.forecastWarned,
                            reminded: old?.reminded)
            if let old, Self.wasReset(old, window) {
                // Nur melden, wenn vorher auch gewarnt wurde, sonst käme alle fünf Stunden eine Mitteilung.
                if announceReset, old.warnedLevel > 0, !isBlocked {
                    result.append(Message(id: "\(window.id)-frei", title: tr("Claude ist wieder frei", "Claude is available again"),
                                          body: tr("\(window.title): jetzt bei \(percentText(window.percent)).",
                                                   "\(window.title): now at \(percentText(window.percent)).")))
                }
                mark.warnedLevel = 0
                mark.forecastHits = nil
                mark.forecastWarned = nil
                mark.reminded = nil
            }
            // Erst wenn zwei Abfragen nacheinander dasselbe ergeben, gilt die Prognose als stabil.
            var forecast: String?
            if let full = fullAt[window.id], window.percent >= Self.forecastMinimum, window.percent < 100 {
                mark.forecastHits = (mark.forecastHits ?? 0) + 1
                if mark.forecastHits ?? 0 >= 2, mark.forecastWarned != true {
                    let time = relativeTime(full, now: snapshot.fetchedAt)
                    forecast = tr("Bei diesem Tempo \(time) voll.", "At this pace, full \(time).")
                    mark.forecastWarned = true
                }
            } else {
                mark.forecastHits = nil
            }
            if let level = thresholds.filter({ Double($0) <= window.percent }).max(), level > mark.warnedLevel {
                let reset = window.resetsAt.map { tr(" Reset \(relativeTime($0, now: snapshot.fetchedAt)).",
                                                          " Resets \(relativeTime($0, now: snapshot.fetchedAt)).") } ?? ""
                result.append(Message(id: "\(window.id)-\(level)",
                                      title: Self.title(window.percent),
                                      body: "\(window.title).\(forecast.map { " \($0)" } ?? "")\(reset)"))
                mark.warnedLevel = level
            } else if let forecast {
                let reset = window.resetsAt.map { tr(" Der Reset kommt erst \(relativeTime($0, now: snapshot.fetchedAt)).",
                                                     " The reset only comes \(relativeTime($0, now: snapshot.fetchedAt)).") } ?? ""
                result.append(Message(id: "\(window.id)-prognose",
                                      title: tr("Claude-Limit reicht nicht bis zum Reset", "Claude limit won’t last until the reset"),
                                      body: "\(window.title), \(percentText(window.percent)). \(forecast)\(reset)"))
            }
            if mark.reminded != true, let message = Self.reminder(for: window, in: snapshot, reminders) {
                result.append(message)
                mark.reminded = true
            }
            marks[window.id] = mark
        }
        return result
    }

    private static func reminder(for window: UsageWindow, in snapshot: UsageSnapshot, _ reminders: Reminders) -> Message? {
        let isWeek = window.id == "seven_day"
        guard isWeek ? reminders.week : window.id == "five_hour" && reminders.session,
              !reminders.fillsUp.contains(window.id), let reset = window.resetsAt else { return nil }
        let rule = isWeek ? Leftover.week : Leftover.session
        let timeLeft = reset.timeIntervalSince(snapshot.fetchedAt), unused = 100 - window.percent
        // Ist die Woche fast verbraucht, nützt der Rest der Sitzung nichts mehr.
        let weekUsed = snapshot.windows.first { $0.id == "seven_day" }?.percent ?? 0
        guard timeLeft > 0, timeLeft <= rule.lead, unused >= rule.minimum,
              isWeek ? Leftover.isWorthwhile(week: window, start: reminders.weekStart, now: snapshot.fetchedAt) : weekUsed < 90 else { return nil }
        let summary = Leftover.summary(resetsAt: reset, fullSessions: isWeek ? reminders.fullSessions : nil, now: snapshot.fetchedAt)
        return Message(id: "\(window.id)-rest", title: tr("Noch \(percentText(unused)) übrig", "\(percentText(unused)) still unused"),
                       body: "\(window.title). \(summary) " + tr("Ideen dafür stehen unter „Limits“.", "Find ideas for it under “Limits”."))
    }

    static func title(_ percent: Double) -> String {
        tr("Claude-Limit bei \(percentText(percent))", "Claude limit at \(percentText(percent))")
    }

    private static func wasReset(_ old: Mark, _ window: UsageWindow) -> Bool {
        guard let before = old.reset, let after = window.resetsAt else { return window.percent < old.percent }
        // Bei einem Sonder-Reset kann die Reset-Zeit gleich bleiben, dann verrät ihn nur der Prozentwert.
        return after.timeIntervalSince(before) > 600 || old.percent - window.percent >= HistoryPoint.resetDrop
    }
}

/// Verschickt die Mitteilungen über die macOS-Mitteilungszentrale.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var problem: String?
    /// Im Stil "Vorübergehend" blendet macOS Banner nach fünf Sekunden aus. Nur der Nutzer kann das ändern.
    @Published private(set) var vanishesQuickly = false
    private(set) var isAuthorized = false
    static let systemSettings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!

    private static let key = "notificationMarks"
    private let settings: Settings
    private var planner: NotificationPlanner

    init(settings: Settings) {
        self.settings = settings
        planner = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(NotificationPlanner.self, from: $0) } ?? NotificationPlanner()
        super.init()
    }

    /// Fragt beim ersten Mal nach der Erlaubnis.
    func activate() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        guard settings.wantsNotifications else { problem = nil; return }
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in self.refreshStatus() }
        }
    }

    /// Prüft, ob macOS die Mitteilungen auch wirklich als Banner zeigt.
    func refreshStatus(then next: @escaping @MainActor @Sendable () -> Void = {}) {
        UNUserNotificationCenter.current().getNotificationSettings { status in
            let text = Self.describe(status)
            let isBanner = status.alertStyle == .banner
            let isAuthorized = [.authorized, .provisional].contains(status.authorizationStatus)
            Task { @MainActor in
                self.problem = self.settings.wantsNotifications ? text : nil
                self.vanishesQuickly = isBanner
                self.isAuthorized = isAuthorized
                next()
            }
        }
    }

    nonisolated static func describe(_ status: UNNotificationSettings) -> String? {
        switch status.authorizationStatus {
        case .notDetermined: return tr("macOS wartet noch auf deine Erlaubnis für Mitteilungen.",
                                      "macOS is still waiting for you to allow notifications.")
        case .denied: return tr("Mitteilungen sind in den Systemeinstellungen nicht erlaubt.",
                               "Notifications are not allowed in System Settings.")
        default:
            return status.alertStyle == .none ? tr("Banner sind in den Systemeinstellungen ausgeschaltet.",
                                                   "Banners are turned off in System Settings.") : nil
        }
    }

    func handle(_ snapshot: UsageSnapshot, history: [HistoryPoint]) {
        refreshStatus {
            // Ohne Erlaubnis verwirft macOS Mitteilungen. Dann darf auch keine als verschickt gelten.
            guard self.isAuthorized || !self.settings.wantsNotifications else { return }
            self.notify(snapshot, history: history)
        }
    }

    private func notify(_ snapshot: UsageSnapshot, history: [HistoryPoint]) {
        var fullAt: [String: Date] = [:]
        for window in snapshot.windows {
            if case .fullAt(let date)? = Forecast.make(for: window, history: history, now: snapshot.fetchedAt) {
                fullAt[window.id] = date
            }
        }
        let weekWindow = snapshot.windows.first { $0.id == "seven_day" }, week = weekWindow?.percent ?? 0
        let reminders = NotificationPlanner.Reminders(
            week: settings.remindWeek, session: settings.remindSession,
            fullSessions: Leftover.fullSessions(weekPercent: week, history: history),
            weekStart: weekWindow?.resetsAt.map(history.weekStart), fillsUp: Set(fullAt.keys))
        let messages = planner.messages(for: snapshot,
                                        thresholds: settings.warnEnabled ? settings.thresholds : [],
                                        announceReset: settings.announceReset,
                                        fullAt: settings.warnForecast ? fullAt : [:], reminders: reminders)
        UserDefaults.standard.set(try? JSONEncoder().encode(planner), forKey: Self.key)
        messages.forEach(send)
    }

    func sendTest() {
        refreshStatus()
        send(.init(id: "test", title: NotificationPlanner.title(75),
                   body: tr("So sieht eine Warnung aus.", "This is what a warning looks like.")))
    }

    func send(_ message: NotificationPlanner.Message) {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        // Mit gleicher Kennung würde macOS eine ältere Mitteilung nur still aktualisieren, ohne neues Banner.
        // Deshalb ist jede Kennung einmalig, und die Vorgänger derselben Art werden entfernt.
        let center = UNUserNotificationCenter.current()
        let prefix = message.id + "#"
        let identifier = prefix + UUID().uuidString
        center.getDeliveredNotifications { delivered in
            let old = delivered.map(\.request.identifier).filter { ($0 == message.id || $0.hasPrefix(prefix)) && $0 != identifier }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: old)
        }
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            guard let error else { return }
            Task { @MainActor in self.problem = tr("Mitteilung nicht möglich: \(error.localizedDescription)",
                                                   "Notification failed: \(error.localizedDescription)") }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Ohne .list fehlte die Mitteilung bei geöffnetem Fenster später in der Mitteilungszentrale.
        completionHandler([.banner, .list, .sound])
    }
}
