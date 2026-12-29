//claude
import CoreServices
import CryptoKit
import Foundation

enum InstallError: LocalizedError, Equatable {
    case notAnApp, badLocation, noDownload, unreachable, damaged, wrongContent, notNewer, unsupported, badSignature
    case notReplaced(String)

    var errorDescription: String? {
        switch self {
        case .notAnApp: return tr("Das geht nur mit der fertigen App.", "This only works with the packaged app.")
        case .badLocation:
            return tr("Hier kann sich die App nicht selbst ersetzen. Bewege sie in den Ordner „Programme“ und öffne sie von dort.",
                      "The app can’t replace itself here. Move it to the Applications folder and open it from there.")
        case .noDownload: return tr("Zu dieser Version gibt es keine Datei mit Prüfsumme.", "This version has no file with a checksum.")
        case .unreachable: return tr("Der Download von GitHub hat nicht geklappt.", "The download from GitHub failed.")
        case .damaged: return tr("Die geladene Datei ist unvollständig oder verändert.", "The downloaded file is incomplete or was modified.")
        case .wrongContent: return tr("Das Paket enthält nicht die erwartete App.", "The package does not contain the expected app.")
        case .notNewer: return tr("Das Paket enthält keine neuere Version.", "The package does not contain a newer version.")
        case .unsupported: return tr("Die neue Version läuft nicht auf diesem Mac.", "The new version does not run on this Mac.")
        case .badSignature: return tr("Die Signatur der neuen Version ist ungültig.", "The new version’s signature is invalid.")
        case .notReplaced(let detail):
            return tr("Die App ließ sich nicht ersetzen, die alte Version bleibt: \(detail)", "The app could not be replaced, the old version remains: \(detail)")
        }
    }
}

/// Lädt eine neue Version, prüft sie und setzt sie an die Stelle der laufenden App.
enum Installer {
    static let appName = "Claude Nutzung.app"
    static let maximumSize = 100_000_000
    /// So heißen die neue App vor und die alte nach dem Tausch, unsichtbar neben der laufenden.
    static let hiddenPrefix = ".claude-nutzung-update-"

    private static var workDirectory: URL { UsageClient.dataDirectory().appendingPathComponent("update", isDirectory: true) }

    static func removeWork() { try? FileManager.default.removeItem(at: workDirectory) }

    /// Beim Start: räumt weg, was ein abgebrochenes Update hinterlassen hat.
    static func cleanUp() {
        removeWork()
        guard let app = try? target() else { return }
        let fm = FileManager.default, parent = app.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix(hiddenPrefix) {
            try? fm.removeItem(at: parent.appendingPathComponent(name))
        }
    }

    /// Die laufende App, falls sie sich an ihrem Ort ersetzen lässt.
    static func target(_ bundle: URL = Bundle.main.bundleURL) throws -> URL {
        guard bundle.pathExtension == "app", let path = realPath(bundle) else { throw InstallError.notAnApp }
        let app = URL(fileURLWithPath: path, isDirectory: true)
        // Frisch geladene Apps startet macOS aus einem schreibgeschützten Zufallsordner.
        guard !path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw InstallError.badLocation }
        return app
    }

    // MARK: Laden

    static func download(_ release: Release) async throws -> Data {
        guard let url = release.download, UpdateCheck.isAllowed(url), release.sha256 != nil else { throw InstallError.noDownload }
        guard (1...maximumSize).contains(release.size) else { throw InstallError.damaged }
        let data = try await Download(limit: release.size).run(url)
        try check(data, against: release)
        return data
    }

    static func check(_ data: Data, against release: Release) throws {
        guard let expected = release.sha256 else { throw InstallError.noDownload }
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == release.size, actual == expected else { throw InstallError.damaged }
    }

    // MARK: Prüfen

    /// Entpackt in einen frischen Ordner und liefert die geprüfte App darin.
    static func unpack(_ archive: Data, version: String) async throws -> URL {
        let fm = FileManager.default
        removeWork()
        let folder = workDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let content = folder.appendingPathComponent("inhalt", isDirectory: true)
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("paket.zip")
        try archive.write(to: zip)
        guard run("/usr/bin/ditto", ["-xk", zip.path, content.path]),
              try fm.contentsOfDirectory(atPath: content.path) == [appName] else { throw InstallError.wrongContent }
        let app = content.appendingPathComponent(appName, isDirectory: true)
        try verify(app, version: version)
        return app
    }

    static func verify(_ app: URL, version: String, current: String = UpdateCheck.currentVersion,
                       bundleID: String? = Bundle.main.bundleIdentifier) throws {
        let fm = FileManager.default
        guard type(of: app) == .typeDirectory, hasOnlyInnerLinks(app),
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let bundleID, info["CFBundleIdentifier"] as? String == bundleID,
              info["CFBundleShortVersionString"] as? String == version,
              let name = info["CFBundleExecutable"] as? String, !name.isEmpty, !name.contains("/") else { throw InstallError.wrongContent }
        guard UpdateCheck.isNewer(version, than: current) else { throw InstallError.notNewer }
        let executable = app.appendingPathComponent("Contents/MacOS/\(name)")
        guard type(of: executable) == .typeRegular, fm.isExecutableFile(atPath: executable.path) else { throw InstallError.wrongContent }

        #if arch(arm64)
        let processor = NSBundleExecutableArchitectureARM64
        #else
        let processor = NSBundleExecutableArchitectureX86_64
        #endif
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let needed = info["LSMinimumSystemVersion"] as? String ?? "0"
        guard Bundle(url: app)?.executableArchitectures?.contains(where: { $0.intValue == processor }) == true,
              !UpdateCheck.isNewer(needed, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
        else { throw InstallError.unsupported }
        guard hasValidSignature(app) else { throw InstallError.badSignature }
    }

    private static func hasValidSignature(_ app: URL) -> Bool {
        run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }

    /// Ohne Verknüpfungen zu folgen.
    private static func type(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Verknüpfungen dürfen nicht aus der App hinausführen und nicht ins Leere zeigen.
    private static func hasOnlyInnerLinks(_ app: URL) -> Bool {
        let fm = FileManager.default
        guard let root = realPath(app), let files = fm.enumerator(atPath: app.path) else { return false }
        for case let name as String in files {
            let file = app.appendingPathComponent(name)
            guard let kind = type(of: file) else { return false }
            guard kind == .typeSymbolicLink else { continue }
            guard let link = try? fm.destinationOfSymbolicLink(atPath: file.path), !link.hasPrefix("/"),
                  let real = realPath(file), real.hasPrefix(root + "/") else { return false }
        }
        return true
    }

    private static func realPath(_ url: URL) -> String? {
        guard let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }
        return String(cString: path)
    }

    // MARK: Ersetzen

    /// Legt die neue App erst neben die alte und tauscht dann beide. Bei einem Fehler bleibt die alte an ihrem Platz.
    static func replace(_ target: URL, with app: URL) async throws {
        let fm = FileManager.default
        let hidden = target.deletingLastPathComponent().appendingPathComponent(hiddenPrefix + UUID().uuidString, isDirectory: true)
        guard run("/usr/bin/ditto", [app.path, hidden.path]), hasValidSignature(hidden) else {
            try? fm.removeItem(at: hidden)
            throw InstallError.notReplaced("ditto")
        }
        // Tauscht in einem Schritt, so fehlt die App nie. Das können nicht alle Dateisysteme.
        if renamex_np(hidden.path, target.path, UInt32(RENAME_SWAP)) != 0 {
            do { try replaceStepwise(target, with: hidden) } catch {
                try? fm.removeItem(at: hidden)
                throw InstallError.notReplaced(error.localizedDescription)
            }
        }
        // Nach dem Tausch liegt hier die alte App.
        try? fm.removeItem(at: hidden)
    }

    static func replaceStepwise(_ target: URL, with new: URL) throws {
        let fm = FileManager.default
        let backup = target.deletingLastPathComponent().appendingPathComponent(hiddenPrefix + UUID().uuidString, isDirectory: true)
        try fm.moveItem(at: target, to: backup)
        do { try fm.moveItem(at: new, to: target) } catch {
            try fm.moveItem(at: backup, to: target)
            throw error
        }
        try? fm.removeItem(at: backup)
    }

    // MARK: Neustart

    /// Ein Helfer wartet auf das Ende dieses Programms und öffnet dann die neue App.
    /// macOS merkt sich die Signatur zum Pfad und lehnt den ersten Start nach dem Tausch manchmal ab
    /// ("Launch Constraint Violation"). Darum neu anmelden und nachsehen, ob sie wirklich läuft.
    static func relaunch(_ app: URL, after pid: Int32 = ProcessInfo.processInfo.processIdentifier) throws {
        // CLAUDE_USAGE_NO_RELAUNCH ist nur für Tests gedacht.
        guard ProcessInfo.processInfo.environment["CLAUDE_USAGE_NO_RELAUNCH"] == nil else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: app.path)
        LSRegisterURL(app as CFURL, true)
        let script = """
        tries=0
        while kill -0 "$1" 2>/dev/null; do
          tries=$((tries + 1))
          [ "$tries" -gt 150 ] && exit 1
          sleep 0.2
        done
        for pause in 1 2 4 8 15; do
          /usr/bin/open "$2"
          sleep "$pause"
          ps -axo command= | START="$2/Contents/MacOS/" awk 'index($0, ENVIRON["START"]) == 1 { found = 1 } END { exit !found }' && exit 0
        done
        exit 1
        """
        try quiet("/bin/sh", ["-c", script, "sh", "\(pid)", app.path]).run()
    }

    private static func quiet(_ tool: String, _ arguments: [String]) -> Process {
        let process = UsageClient.makeProcess(URL(fileURLWithPath: tool), arguments)
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// Blockiert, daher nur im Hintergrund aufrufen.
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = quiet(tool, arguments)
        guard (try? process.run()) != nil else { return false }
        let killer = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: killer)
        process.waitUntilExit()
        killer.cancel()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }
}

/// Bricht ab, sobald mehr ankommt als angekündigt oder eine Weiterleitung von GitHub wegführt.
private final class Download: NSObject, URLSessionDataDelegate {
    private let limit: Int
    private var data = Data()
    private var isTooLarge = false
    private var continuation: CheckedContinuation<Data, Error>?

    init(limit: Int) { self.limit = limit }

    func run(_ url: URL) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation {
            continuation = $0
            session.dataTask(with: UpdateCheck.request(url)).resume()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map { UpdateCheck.isAllowed($0, redirected: true) } == true ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard data.count + chunk.count <= limit else {
            isTooLarge = true
            return dataTask.cancel()
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 200
        if status != 200 { continuation?.resume(throwing: InstallError.unreachable) }
        else if isTooLarge { continuation?.resume(throwing: InstallError.damaged) }
        else if error != nil { continuation?.resume(throwing: InstallError.unreachable) }
        else { continuation?.resume(returning: data) }
        continuation = nil
    }
}
