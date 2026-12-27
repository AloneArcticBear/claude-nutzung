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
    }

    struct Message: Equatable {
        let id: String
        let title: String
        let body: String
    }

    private(set) var marks: [String: Mark] = [:]

    /// Darunter ist die Hochrechnung noch zu wacklig für eine Warnung.
    private static let forecastMinimum = 25.0

    /// "fullAt" enthält je Limit den Zeitpunkt, zu dem es laut Prognose vor dem Reset voll wäre.
    mutating func messages(for snapshot: UsageSnapshot, thresholds: Set<Int>, announceReset: Bool,
                           fullAt: [String: Date] = [:]) -> [Message] {
        var result: [Message] = []
        for window in snapshot.windows where window.id != "extra_usage" {
            let old = marks[window.id]
            var mark = Mark(reset: window.resetsAt, percent: window.percent, warnedLevel: old?.warnedLevel ?? 0,
                            forecastHits: old?.forecastHits, forecastWarned: old?.forecastWarned)
            if let old, Self.wasReset(old, window) {
                // Nur melden, wenn vorher auch gewarnt wurde, sonst käme alle fünf Stunden eine Mitteilung.
                if announceReset, old.warnedLevel > 0 {
                    result.append(Message(id: "\(window.id)-frei", title: tr("Claude ist wieder frei", "Claude is available again"),
                                          body: tr("\(window.title): jetzt bei \(percentText(window.percent)).",
                                                   "\(window.title): now at \(percentText(window.percent)).")))
                }
                mark.warnedLevel = 0
                mark.forecastHits = nil
                mark.forecastWarned = nil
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
            marks[window.id] = mark
        }
        return result
    }

    static func title(_ percent: Double) -> String {
        tr("Claude-Limit bei \(percentText(percent))", "Claude limit at \(percentText(percent))")
    }

    private static func wasReset(_ old: Mark, _ window: UsageWindow) -> Bool {
        if let before = old.reset, let after = window.resetsAt { return after.timeIntervalSince(before) > 600 }
        return window.percent < old.percent
    }
}

/// Verschickt die Mitteilungen über die macOS-Mitteilungszentrale.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var problem: String?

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
    func refreshStatus() {
        guard settings.wantsNotifications else { problem = nil; return }
        UNUserNotificationCenter.current().getNotificationSettings { status in
            let text = Self.describe(status)
            Task { @MainActor in self.problem = text }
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
        var fullAt: [String: Date] = [:]
        for window in snapshot.windows where settings.warnForecast {
            if case .fullAt(let date)? = Forecast.make(for: window, history: history, now: snapshot.fetchedAt) {
                fullAt[window.id] = date
            }
        }
        let messages = planner.messages(for: snapshot,
                                        thresholds: settings.warnEnabled ? settings.thresholds : [],
                                        announceReset: settings.announceReset, fullAt: fullAt)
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
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil)) { error in
            guard let error else { return }
            Task { @MainActor in self.problem = tr("Mitteilung nicht möglich: \(error.localizedDescription)",
                                                   "Notification failed: \(error.localizedDescription)") }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
