//claude
import Foundation

/// Fragt auf GitHub nach der neuesten Version. Dabei werden keine Nutzungsdaten übertragen.
enum UpdateCheck {
    private static let repository = "AloneArcticBear/claude-nutzung"
    static let page = URL(string: "https://github.com/\(repository)/releases/latest")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        func numbers(_ text: String) -> [Int] { text.split(separator: ".").map { Int($0) ?? 0 } }
        let (new, old) = (numbers(version), numbers(current))
        for index in 0..<max(new.count, old.count) {
            let (left, right) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if left != right { return left > right }
        }
        return false
    }

    /// Nimmt nur reine Versionsnummern wie "v1.3" an.
    static func version(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return version.range(of: #"^\d{1,4}(\.\d{1,4}){0,3}$"#, options: .regularExpression) == nil ? nil : version
    }

    static func latestVersion() async throws -> String {
        // CLAUDE_USAGE_UPDATE_URL ist nur für Tests gedacht.
        let address = ProcessInfo.processInfo.environment["CLAUDE_USAGE_UPDATE_URL"]
            ?? "https://api.github.com/repos/\(repository)/releases/latest"
        var request = URLRequest(url: URL(string: address)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Claude-Nutzung", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
        guard let version = version(in: data) else { throw URLError(.cannotParseResponse) }
        return version
    }
}

@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable { case unknown, checking, upToDate, failed }

    /// Gesetzt, wenn es eine neuere Version gibt.
    @Published private(set) var available: String?
    @Published private(set) var status = Status.unknown

    private let settings: Settings
    private let defaults = UserDefaults.standard
    private var nextTry = Date.distantPast

    init(settings: Settings) {
        self.settings = settings
        available = defaults.string(forKey: "latestVersion").flatMap(newer)
    }

    /// Einmal am Tag, nach einem Fehler frühestens nach einer Stunde wieder.
    func checkIfDue(now: Date = NetworkClock.now) {
        guard settings.checkUpdates, now >= nextTry else { return }
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date, last <= now, now.timeIntervalSince(last) < 86_400 { return }
        check()
    }

    func check() {
        guard status != .checking else { return }
        status = .checking
        nextTry = NetworkClock.now.addingTimeInterval(3600)
        Task {
            do {
                let version = try await UpdateCheck.latestVersion()
                defaults.set(version, forKey: "latestVersion")
                defaults.set(NetworkClock.now, forKey: "lastUpdateCheck")
                available = newer(version)
                status = .upToDate
            } catch {
                status = .failed
            }
        }
    }

    private func newer(_ version: String) -> String? {
        UpdateCheck.isNewer(version, than: UpdateCheck.currentVersion) ? version : nil
    }
}
