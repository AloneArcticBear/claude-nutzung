//claude
import AppKit

/// Fragt auf GitHub nach den Versionen. Dabei werden keine Nutzungsdaten übertragen.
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
    static func version(of tag: String) -> String? {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return version.range(of: #"^\d{1,4}(\.\d{1,4}){0,3}$"#, options: .regularExpression) == nil ? nil : version
    }

    /// Fertige Versionen aus der Antwort von GitHub, die höchste zuerst. Auf die Reihenfolge dort ist kein Verlass.
    static func releases(in data: Data, testing: Bool = testAddress != nil) -> [Release] {
        let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        var seen: Set<String> = []
        return list.compactMap { raw -> Release? in
            guard raw["draft"] as? Bool != true, raw["prerelease"] as? Bool != true,
                  let version = (raw["tag_name"] as? String).flatMap(version(of:)), seen.insert(version).inserted else { return nil }
            let assets = raw["assets"] as? [[String: Any]] ?? []
            let asset = assets.first { $0["name"] as? String == "Claude-Nutzung.zip" }
            let url = (asset?["browser_download_url"] as? String).flatMap(URL.init(string:))
            return Release(version: version, notes: raw["body"] as? String ?? "",
                           date: UsageClient.parseDate(raw["published_at"] as? String),
                           download: url.flatMap { isAllowed($0, testing: testing) ? $0 : nil },
                           size: asset?["size"] as? Int ?? 0, sha256: checksum(asset?["digest"] as? String))
        }
        .sorted { isNewer($0.version, than: $1.version) }
    }

    /// "sha256:<hex>" wie bei GitHub.
    static func checksum(_ digest: String?) -> String? {
        guard let digest = digest?.lowercased(),
              digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil else { return nil }
        return String(digest.dropFirst(7))
    }

    /// Geladen wird nur von GitHub. Dateien und der eigene Mac sind nur bei Tests erlaubt.
    static func isAllowed(_ url: URL, redirected: Bool = false, testing: Bool = testAddress != nil) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if testing, url.isFileURL || (url.scheme == "http" && host == "127.0.0.1") { return true }
        guard url.scheme?.lowercased() == "https", url.user == nil, url.port == nil || url.port == 443 else { return false }
        return host == "github.com" || (redirected && host.hasSuffix(".githubusercontent.com"))
    }

    /// CLAUDE_USAGE_UPDATE_URL ist nur für Tests gedacht.
    static let testAddress = ProcessInfo.processInfo.environment["CLAUDE_USAGE_UPDATE_URL"]

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Claude-Nutzung", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func fetchReleases() async throws -> [Release] {
        guard let url = URL(string: testAddress ?? "https://api.github.com/repos/\(repository)/releases?per_page=15")
        else { throw URLError(.badURL) }
        var request = request(url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
        let releases = releases(in: data)
        guard !releases.isEmpty else { throw URLError(.cannotParseResponse) }
        return releases
    }
}

/// Eine Version auf GitHub.
struct Release: Codable, Equatable, Identifiable {
    let version: String
    /// Beschreibung wie auf GitHub: erst Deutsch, dann Englisch, jeweils mit Installationshinweis.
    let notes: String
    let date: Date?
    /// nil, wenn es keine passende Datei gibt.
    let download: URL?
    let size: Int
    let sha256: String?

    var id: String { version }

    /// Nur die Neuerungen in einer Sprache. Fehlt sie, dann die andere, damit nie nichts dasteht.
    func notes(german: Bool) -> String {
        let all = notes.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        func isMatch(_ line: String, _ pattern: String) -> Bool {
            line.range(of: "^\\s*" + pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let lines = all.filter { !isMatch($0, #"[*_]*English below[*_.:]*\s*$"#) }
        let isRule = { (line: String) in isMatch(line, #"-{3,}\s*$"#) }
        // Der englische Teil beginnt an der Trennlinie nach dem deutschen Installationshinweis, sonst an seiner ersten Überschrift.
        let install = lines.firstIndex { isMatch($0, #"(#+ |\*\*)Installieren"#) }
        let split = install.flatMap { start in lines[start...].firstIndex(where: isRule) }
            ?? lines.firstIndex { isMatch($0, #"(#+ |\*\*)(What[’']s new|New|Fixed|Improved|Changed|Added|Removed)\b"#) }
            ?? (lines.count < all.count ? lines.firstIndex(where: isRule) : nil)

        func clean(_ part: ArraySlice<String>) -> String {
            var isInstall = false
            return part.filter { line in
                if isMatch(line, #"(#+ |\*\*)Install(ieren|ation|ing)?\b"#) { isInstall = true }
                else if isMatch(line, "#+ ") { isInstall = false }
                return !isInstall && !isRule(line)
            }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let parts = split.map { [clean(lines[..<$0]), clean(lines[$0...])] } ?? [clean(lines[...])]
        let wanted = german ? parts : parts.reversed()
        return wanted.first { !$0.isEmpty } ?? notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable { case unknown, checking, upToDate, failed, downloading, installing, installFailed(String) }

    /// Gesetzt, wenn es eine neuere Version gibt.
    @Published private(set) var available: String?
    @Published private(set) var status = Status.unknown
    /// Neueste Version zuerst. Liegt auch auf der Platte, damit sie ohne Internet zu sehen ist.
    @Published private(set) var releases: [Release]

    var isBusy: Bool { [.checking, .downloading, .installing].contains(status) }
    /// Ob ein Neustart gerade niemanden stört. Gilt nur für automatische Updates.
    var canRestart: () -> Bool = { true }
    /// Beendet die alte Version, nachdem die neue an ihrem Platz liegt.
    var finish: (String) -> Void = { _ in NSApplication.shared.terminate(nil) }

    private let settings: Settings
    private let defaults = UserDefaults.standard
    private var nextTry = Date.distantPast
    private static var cache: URL { UsageClient.dataDirectory().appendingPathComponent("versionen.json") }

    init(settings: Settings) {
        self.settings = settings
        releases = (try? JSONDecoder().decode([Release].self, from: Data(contentsOf: Self.cache))) ?? []
        available = defaults.string(forKey: "latestVersion").flatMap(newer)
    }

    /// Einmal am Tag, nach einem Fehler frühestens nach einer Stunde wieder.
    /// Installiert auf Wunsch auch, sobald ein Neustart nicht stört.
    func checkIfDue(now: Date = NetworkClock.now) {
        guard settings.checkUpdates, !isBusy else { return }
        if now >= nextTry, Self.isDue(defaults.object(forKey: "lastUpdateCheck") as? Date, now: now) { return check() }
        guard settings.autoInstall, now >= nextTry, let available, canRestart() else { return }
        // Dieselbe Version höchstens einmal am Tag versuchen. Gleich merken, das bremst auch nach einem Absturz.
        if defaults.string(forKey: "autoInstallVersion") == available,
           !Self.isDue(defaults.object(forKey: "autoInstallDate") as? Date, now: now) { return }
        defaults.set(available, forKey: "autoInstallVersion")
        defaults.set(now, forKey: "autoInstallDate")
        install(automatic: true)
    }

    nonisolated static func isDue(_ last: Date?, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= 86_400
    }

    func check() {
        guard !isBusy else { return }
        status = .checking
        nextTry = NetworkClock.now.addingTimeInterval(3600)
        Task {
            do {
                try await refresh()
                nextTry = .distantPast
                status = .upToDate
            } catch {
                status = .failed
            }
        }
    }

    /// Lädt die neueste Version, prüft sie, ersetzt die App und startet sie neu.
    func install() { install(automatic: false) }

    private func install(automatic: Bool) {
        guard !isBusy else { return }
        status = .checking
        Task {
            defer { Installer.removeWork() }
            do {
                let target = try Installer.target()
                do { try await refresh() } catch { throw InstallError.unreachable }
                guard let available, let release = releases.first(where: { $0.version == available }) else {
                    status = .upToDate
                    return
                }
                status = .downloading
                let archive = try await Installer.download(release)
                status = .installing
                let app = try await Installer.unpack(archive, version: release.version)
                if automatic, !canRestart() {
                    // Inzwischen wird die App benutzt: beim nächsten ruhigen Moment noch einmal.
                    defaults.removeObject(forKey: "autoInstallVersion")
                    status = .upToDate
                    return
                }
                try await Installer.replace(target, with: app)
                defaults.set(UpdateCheck.currentVersion, forKey: "updatedFrom")
                defaults.synchronize()
                Installer.removeWork()
                try Installer.relaunch(target)
                finish(release.version)
            } catch InstallError.unreachable where automatic {
                // Ohne Internet ist nichts verloren: in einer Stunde noch einmal, ohne Fehlermeldung.
                defaults.removeObject(forKey: "autoInstallVersion")
                nextTry = NetworkClock.now.addingTimeInterval(3600)
                status = .failed
            } catch {
                status = .installFailed(error.localizedDescription)
            }
        }
    }

    private func refresh() async throws {
        let list = try await UpdateCheck.fetchReleases()
        releases = list
        try? FileManager.default.createDirectory(at: UsageClient.dataDirectory(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: Self.cache, options: .atomic)
        defaults.set(list[0].version, forKey: "latestVersion")
        defaults.set(NetworkClock.now, forKey: "lastUpdateCheck")
        available = newer(list[0].version)
    }

    private func newer(_ version: String) -> String? {
        UpdateCheck.isNewer(version, than: UpdateCheck.currentVersion) ? version : nil
    }
}
