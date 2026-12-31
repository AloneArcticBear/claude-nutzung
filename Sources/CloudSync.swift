//claude
import CryptoKit
import Foundation
import IOKit

/// Teilt die Token-Statistik über einen gemeinsamen Ordner mit deinen anderen Macs. Voreingestellt ist iCloud Drive,
/// es geht aber jeder Ordner, den ein anderes Programm abgleicht, zum Beispiel Google Drive oder ein Netzlaufwerk.
/// Jeder Mac schreibt nur seine eigene Datei und liest die der anderen, daher gibt es keine Konflikte.
enum CloudSync {
    struct Device: Codable, Equatable, Identifiable {
        let id: String
        var name: String
        let updated: Date
    }

    struct Record: Codable, Equatable {
        let id: String
        let date: Date
        let model: String
        let project: String
        let tokens: Int
        let cost: Double
        /// Nur die Kennung, der Titel bleibt auf dem Mac. Fehlt vor Version 1.10.
        var session: String?
    }

    struct File: Codable, Equatable {
        let version: Int
        let device: Device
        let records: [Record]
        /// Tagessummen für die Langzeit-Statistik. Fehlt bei Dateien aus Version 1.2.
        var days: [DayRecord]?
        var completeSince: String?
        /// Verlauf der Limits, damit ihn auch Macs sehen, die zu der Zeit aus waren. Kommt aus einer eigenen, kleinen Datei:
        /// Er ändert sich viel öfter als der Rest, der sonst jedes Mal mit hochgeladen würde.
        var history: [HistoryPoint]?
    }

    enum SyncError: LocalizedError {
        case noCloudDrive
        case unreachable(String)
        case notWritable
        case hanging

        var errorDescription: String? {
            switch self {
            case .noCloudDrive: return tr("iCloud Drive ist auf diesem Mac nicht eingeschaltet.", "iCloud Drive is not turned on on this Mac.")
            case .unreachable(let name): return tr("Der Ordner „\(name)“ ist gerade nicht erreichbar. Bis dahin siehst du den letzten Stand.",
                                                   "The folder “\(name)” can’t be reached right now. Until then, you see the last known data.")
            case .hanging:
                return tr("Der Ordner für den Abgleich antwortet nicht. Bis dahin siehst du den letzten Stand.",
                          "The sync folder isn’t responding. Until then, you see the last known data.")
            case .notWritable:
                return tr("In diesem Ordner kann die App nichts speichern. In Google Drive geht „Meine Ablage“ oder ein Ordner darin.",
                          "The app can’t save anything in this folder. In Google Drive, use “My Drive” or a folder inside it.")
            }
        }
    }

    private static let version = 1
    private static let maxAge: TimeInterval = 31 * 86_400

    /// Bleibt gleich, auch wenn der Computername wechselt. Die Hardware-ID selbst wird nicht geteilt.
    static let ownID: String = {
        if let override = ProcessInfo.processInfo.environment["CLAUDE_USAGE_DEVICE"] { return override }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? Host.current().localizedName ?? "mac"
        return SHA256.hash(data: Data("claude-nutzung:\(uuid)".utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }()

    /// Bleibt bis zum nächsten Start fest, damit er zu den bereits ausgewerteten Daten passt.
    static let ownName = ProcessInfo.processInfo.environment["CLAUDE_USAGE_DEVICE"] ?? Host.current().localizedName ?? tr("Dieser Mac", "This Mac")

    private static let folderName = "Claude Nutzung"

    /// "custom" ist der gewählte Ordner, leer steht für iCloud Drive.
    /// Der Unterordner entsteht nur beim Auswählen. Fehlt er später, ist das Laufwerk nicht eingebunden: Programme wie
    /// rclone lassen dann einen leeren, gewöhnlichen Ordner zurück, in den nichts geschrieben werden darf.
    static func folder(_ custom: String) throws -> URL {
        let folder = try location(custom)
        if !custom.isEmpty, !FileManager.default.fileExists(atPath: folder.path) { throw SyncError.unreachable(displayName(custom)) }
        return folder
    }

    private static func location(_ custom: String) throws -> URL {
        // CLAUDE_USAGE_SYNC ist nur für Tests gedacht und hat immer Vorrang.
        if let override = ProcessInfo.processInfo.environment["CLAUDE_USAGE_SYNC"] { return URL(fileURLWithPath: override) }
        if !custom.isEmpty {
            let chosen = URL(fileURLWithPath: custom, isDirectory: true)
            var isFolder: ObjCBool = false
            // Nie selbst anlegen: Fehlt das Laufwerk, entstünde dort sonst ein gewöhnlicher Ordner.
            guard FileManager.default.fileExists(atPath: custom, isDirectory: &isFolder), isFolder.boolValue else {
                throw SyncError.unreachable(displayName(custom))
            }
            // Auf dem zweiten Mac wählt man vielleicht gleich den Unterordner aus.
            return chosen.lastPathComponent == folderName ? chosen : chosen.appendingPathComponent(folderName, isDirectory: true)
        }
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { throw SyncError.noCloudDrive }
        return drive.appendingPathComponent(folderName, isDirectory: true)
    }

    /// "Google Drive, Meine Ablage" statt des langen Pfads, in dem auch die E-Mail-Adresse steht.
    static func displayName(_ custom: String) -> String {
        guard !custom.isEmpty else { return "iCloud Drive" }
        let parts = URL(fileURLWithPath: custom).pathComponents
        guard let index = parts.firstIndex(of: "CloudStorage"), index + 1 < parts.count else { return parts.last ?? custom }
        var service = String(parts[index + 1].prefix { $0 != "-" })
        if service == "GoogleDrive" { service = "Google Drive" }
        return index + 2 < parts.count ? "\(service), \(parts[parts.count - 1])" : service
    }

    /// Prüft beim Auswählen, ob die App dort schreiben darf.
    static func prepare(_ custom: String) throws {
        let folder = try location(custom)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let probe = folder.appendingPathComponent(".test-\(ownID)")
            try Data().write(to: probe)
            try FileManager.default.removeItem(at: probe)
        } catch { throw SyncError.notWritable }
    }

    /// Schreibt die eigene Statistik und liefert sie zusammen mit den anderen Macs zurück. Blockiert.
    static func exchange(_ own: [TokenStatistics.Entry], archive: Archive, history: [HistoryPoint] = [], in custom: String,
                         now: Date = NetworkClock.now) throws -> (entries: [TokenStatistics.Entry], others: [File]) {
        let folder = try folder(custom)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(own, archive, to: folder, now: now)
        try write(history.currentAccount.forSharing(), to: folder)
        let others = read(from: folder)
        if others != lastKnown() { try? JSONEncoder().encode(others).write(to: lastKnownFile, options: .atomic) }
        return (merge(own, others, now: now), others)
    }

    /// Letzter Stand der anderen Macs, falls der Ordner gerade fehlt.
    private static var lastKnownFile: URL { UsageClient.dataDirectory().appendingPathComponent("andere-macs.json") }

    static func lastKnown() -> [File] {
        (try? Data(contentsOf: lastKnownFile)).flatMap { try? JSONDecoder().decode([File].self, from: $0) } ?? []
    }

    static func forgetOthers() { try? FileManager.default.removeItem(at: lastKnownFile) }

    /// Ein hängendes Netzlaufwerk blockiert jeden Zugriff. Dann geht es nach einer Minute ohne weiter,
    /// und solange der alte Zugriff noch hängt, kommt kein neuer dazu.
    static func limited<Value>(seconds: Double = 60, _ work: @escaping () throws -> Value) throws -> Value {
        guard gate.wait(timeout: .now()) == .success else { throw SyncError.hanging }
        let done = DispatchSemaphore(value: 0)
        var result: Result<Value, Error>?
        Thread.detachNewThread {
            let value = Result { try work() }
            gate.signal()
            result = value
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success, let result else { throw SyncError.hanging }
        return try result.get()
    }

    private static let gate = DispatchSemaphore(value: 1)

    /// Entfernt nur die Datei dieses Macs, die anderen bleiben unberührt.
    static func removeOwn(from custom: String) throws {
        let folder = try folder(custom)
        for file in [folder.appendingPathComponent("\(ownID).json"), historyFile(ownID, in: folder)]
        where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    /// Eine Antwort zählt nur einmal, auch wenn die Protokolle auf einen anderen Mac kopiert wurden.
    static func merge(_ own: [TokenStatistics.Entry], _ others: [File], now: Date) -> [TokenStatistics.Entry] {
        var known = Set(own.map(\.id))
        var result = own
        for file in others {
            for record in file.records
            where now.timeIntervalSince(record.date) < maxAge && known.insert(record.id).inserted {
                result.append(.init(id: record.id, date: record.date, model: record.model, project: record.project,
                                    device: file.device.name, deviceID: file.device.id, tokens: record.tokens, cost: record.cost, session: record.session))
            }
        }
        return result
    }

    private static func write(_ entries: [TokenStatistics.Entry], _ archive: Archive, to folder: URL, now: Date) throws {
        let records = entries.filter { now.timeIntervalSince($0.date) < maxAge }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            .map { Record(id: $0.id, date: $0.date, model: $0.model, project: $0.project, tokens: $0.tokens, cost: $0.cost, session: $0.session) }
        let url = folder.appendingPathComponent("\(ownID).json")
        // Unverändertes höchstens einmal pro Stunde neu hochladen.
        if let old = decode(url), old.records == records, old.days == archive.days, old.device.name == ownName,
           now.timeIntervalSince(old.device.updated) < 3600 { return }
        let file = File(version: version, device: Device(id: ownID, name: ownName, updated: now), records: records,
                        days: archive.days, completeSince: archive.completeSince)
        try JSONEncoder().encode(file).write(to: url, options: .atomic)
    }

    private static func historyFile(_ id: String, in folder: URL) -> URL { folder.appendingPathComponent("\(id)-verlauf.json") }

    private static func decodeHistory(_ url: URL) -> [HistoryPoint]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([HistoryPoint].self, from: $0) }
    }

    /// Unverändertes höchstens einmal pro Stunde neu hochladen.
    private static func write(_ history: [HistoryPoint], to folder: URL) throws {
        guard let last = history.last else { return }
        let url = historyFile(ownID, in: folder)
        if let old = decodeHistory(url), let oldLast = old.last, oldLast.session == last.session, oldLast.week == last.week,
           last.date.timeIntervalSince(oldLast.date) < 3600, old.isSameAccount(as: history) == true || history.allSatisfy({ $0.weekReset == nil }) { return }
        try JSONEncoder().encode(history).write(to: url, options: .atomic)
    }

    private static func read(from folder: URL) -> [File] {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var names: Set<String> = [ownName]
        let known = lastKnown()
        return urls.sorted { $0.path < $1.path }.compactMap { url -> File? in
            guard url.pathExtension == "json", !url.lastPathComponent.hasSuffix("-verlauf.json"), url.deletingPathExtension().lastPathComponent != ownID else { return nil }
            // Noch nicht geladene Dateien anfordern und erst beim nächsten Mal lesen.
            // Andere Dienste laden beim Lesen von selbst.
            let isCloud = url.path.contains("/Library/Mobile Documents/")
            let status = !isCloud ? nil : try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
            if status != nil, status != .current { try? fm.startDownloadingUbiquitousItem(at: url) }
            if status == .notDownloaded { return nil }
            // Konfliktkopien enthalten dieselbe Geräte-ID, aber einen anderen Dateinamen.
            // Eine halb übertragene Datei ist unlesbar, dann gilt der letzte Stand.
            let id = url.deletingPathExtension().lastPathComponent
            guard let file = decode(url) ?? known.first(where: { $0.device.id == id }), file.device.id == url.deletingPathExtension().lastPathComponent,
                  file.device.id != ownID else { return nil }
            var device = file.device
            var number = 2
            while !names.insert(device.name).inserted {
                device.name = "\(file.device.name) (\(number))"
                number += 1
            }
            return File(version: file.version, device: device, records: file.records,
                        days: file.days, completeSince: file.completeSince, history: decodeHistory(historyFile(id, in: folder)) ?? known.first { $0.device.id == id }?.history)
        }
    }

    private static func decode(_ url: URL) -> File? {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data), file.version == version else { return nil }
        return file
    }
}

/// Merkt sich, in welchen Ordnern eine Datei dieses Macs liegt. Ist einer beim Aufräumen nicht erreichbar, klappt es später.
enum SyncFolders {
    private static let oldKey = "syncWasActive"
    private static var file: URL { UsageClient.dataDirectory().appendingPathComponent("abgleich.json") }

    static func load() -> [String] {
        if let data = try? Data(contentsOf: file), let folders = try? JSONDecoder().decode([String].self, from: data) { return folders }
        // Bis Version 1.7.3 gab es nur iCloud Drive.
        return UserDefaults.standard.bool(forKey: oldKey) ? [""] : []
    }

    private static func save(_ folders: [String]) {
        if let data = try? JSONEncoder().encode(folders) { try? data.write(to: file, options: .atomic) }
    }

    static func add(_ folder: String) {
        let folders = load()
        if !folders.contains(folder) { save(folders + [folder]) }
    }

    /// Liefert eine Fehlermeldung, wenn etwas liegen geblieben ist.
    static func clean(except current: String?) -> String? {
        let folders = load()
        guard folders.contains(where: { $0 != current }) else { return nil }
        let target = current.flatMap { try? CloudSync.folder($0).standardizedFileURL.path }
        var problem: String?
        let left = folders.filter { folder in
            if folder == current { return true }
            // Solange der neue Ordner nicht erreichbar ist, bleibt der alte, wie er ist.
            if current != nil, target == nil { return true }
            do {
                // Derselbe Ordner kann auf zwei Arten gewählt sein.
                if try CloudSync.folder(folder).standardizedFileURL.path != target { try CloudSync.removeOwn(from: folder) }
                return false
            } catch {
                problem = error.localizedDescription
                return true
            }
        }
        if left != folders { save(left) }
        return problem
    }
}

/// Alles, was der Statistik-Reiter braucht.
struct StatisticsResult {
    let statistics: TokenStatistics
    let longTerm: LongTerm
    let estimate: UsageEstimate
    let others: [CloudSync.Device]
    let syncError: String?
    /// Verlauf anderer Macs mit demselben Konto.
    let sharedHistory: [[HistoryPoint]]
    /// Macs, die mit einem anderen Claude-Konto angemeldet sind.
    let otherAccounts: Set<String>

    /// Blockiert, daher nur im Hintergrund aufrufen.
    static func load(history: [HistoryPoint], sync: Bool, folder: String) -> StatisticsResult {
        // Beim ersten Mal alles übernehmen, was an Protokollen noch da ist.
        let clock = NetworkClock.isEnabled ? ClockLog.load() : ClockLog()
        let own = TokenStatistics.scan(allFiles: !DayArchive.exists, clock: clock)
        let archive = DayArchive.update(with: own.entries, clock: clock)
        var entries = own.entries
        var others: [CloudSync.File] = []
        var problem: String?
        do {
            if sync {
                (entries, others) = try CloudSync.limited {
                    // Erst merken, wenn der Ordner erreichbar war, sonst bliebe ein falscher für immer in der Liste.
                    _ = try CloudSync.folder(folder)
                    SyncFolders.add(folder)
                    return try CloudSync.exchange(own.entries, archive: archive, history: history, in: folder, now: own.scannedAt)
                }
            } else {
                CloudSync.forgetOthers()
            }
        } catch {
            problem = error.localizedDescription
            others = CloudSync.lastKnown()
            entries = CloudSync.merge(own.entries, others, now: own.scannedAt)
        }
        // Nach dem Ausschalten oder einem Wechsel die eigene Datei im alten Ordner löschen.
        let cleanup = SyncFolders.load().contains { $0 != (sync ? folder : nil) }
            ? (try? CloudSync.limited { SyncFolders.clean(except: sync ? folder : nil) }) ?? nil : nil
        if !sync { problem = cleanup }
        let foreign = Set(others.filter { $0.history.flatMap(history.isSameAccount) == false }.map(\.device.id))
        let shared = others.filter { $0.history.flatMap(history.isSameAccount) == true }.compactMap(\.history)
        return StatisticsResult(statistics: TokenStatistics(entries: entries, scannedAt: own.scannedAt, titles: own.titles),
                                longTerm: LongTerm(own: archive, others: others, entries: entries, now: own.scannedAt),
                                estimate: UsageEstimate(history: history.filled(with: shared, now: own.scannedAt),
                                                        // Ein anderes Konto belastet dieses Limit nicht.
                                                        entries: entries.filter { !foreign.contains($0.deviceID) }),
                                others: others.map(\.device), syncError: problem, sharedHistory: shared, otherAccounts: foreign)
    }
}
