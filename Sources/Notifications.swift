//claude
import Foundation
import UserNotifications

/// Entscheidet, welche Mitteilungen fällig sind. Jede Schwelle meldet sich pro Zeitfenster nur einmal.
struct NotificationPlanner: Codable, Equatable {
    struct Mark: Codable, Equatable {
        var reset: Date?
        var percent: Double
        var warnedLevel: Int
    }

    struct Message: Equatable {
        let id: String
        let title: String
        let body: String
    }

    private(set) var marks: [String: Mark] = [:]

    mutating func messages(for snapshot: UsageSnapshot, thresholds: Set<Int>, announceReset: Bool) -> [Message] {
        var result: [Message] = []
        for window in snapshot.windows where window.id != "extra_usage" {
            let old = marks[window.id]
            var mark = Mark(reset: window.resetsAt, percent: window.percent, warnedLevel: old?.warnedLevel ?? 0)
            if let old, Self.wasReset(old, window) {
                // Nur melden, wenn vorher auch gewarnt wurde, sonst käme alle fünf Stunden eine Mitteilung.
                if announceReset, old.warnedLevel > 0 {
                    result.append(Message(id: "\(window.id)-frei", title: "Claude ist wieder frei",
                                          body: "\(window.title): jetzt bei \(Int(window.percent.rounded())) %."))
                }
                mark.warnedLevel = 0
            }
            if let level = thresholds.filter({ Double($0) <= window.percent }).max(), level > mark.warnedLevel {
                let reset = window.resetsAt.map { " Reset \(relativeTime($0, now: snapshot.fetchedAt))." } ?? ""
                result.append(Message(id: "\(window.id)-\(level)",
                                      title: "Claude-Limit bei \(Int(window.percent.rounded())) %",
                                      body: "\(window.title).\(reset)"))
                mark.warnedLevel = level
            }
            marks[window.id] = mark
        }
        return result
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
        case .notDetermined: return "macOS wartet noch auf deine Erlaubnis für Mitteilungen."
        case .denied: return "Mitteilungen sind in den Systemeinstellungen nicht erlaubt."
        default: return status.alertStyle == .none ? "Banner sind in den Systemeinstellungen ausgeschaltet." : nil
        }
    }

    func handle(_ snapshot: UsageSnapshot) {
        let messages = planner.messages(for: snapshot,
                                        thresholds: settings.warnEnabled ? settings.thresholds : [],
                                        announceReset: settings.announceReset)
        UserDefaults.standard.set(try? JSONEncoder().encode(planner), forKey: Self.key)
        messages.forEach(send)
    }

    func sendTest() {
        refreshStatus()
        send(.init(id: "test", title: "Claude-Limit bei 75 %", body: "So sieht eine Warnung aus."))
    }

    private func send(_ message: NotificationPlanner.Message) {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil)) { error in
            guard let error else { return }
            Task { @MainActor in self.problem = "Mitteilung nicht möglich: \(error.localizedDescription)" }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
