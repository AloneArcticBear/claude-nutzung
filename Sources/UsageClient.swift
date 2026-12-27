//claude
import Foundation

/// Ein Limit-Fenster, z. B. "5 Stunden" oder "Woche".
struct UsageWindow: Identifiable, Equatable {
    let id: String
    /// Nur bei Limits, die für ein einzelnes Modell gelten.
    var model: String?
    let percent: Double
    let resetsAt: Date?

    var title: String {
        switch id {
        case "five_hour": return tr("Aktuelle Sitzung (5 Std.)", "Current session (5 h)")
        case "seven_day": return tr("Woche, alle Modelle", "Week, all models")
        case "extra_usage": return tr("Zusätzliche Nutzung", "Extra usage")
        default: return tr("Woche, \(model ?? "Modell")", "Week, \(model ?? "model")")
        }
    }
}

struct UsageSnapshot: Equatable {
    let plan: String?
    let windows: [UsageWindow]
    let fetchedAt: Date

    var session: UsageWindow? { windows.first { $0.id == "five_hour" } }
}

enum UsageError: LocalizedError, Equatable {
    case cliMissing
    case notLoggedIn
    case limitsUnavailable
    case timeout
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .cliMissing: return tr("Claude Code wurde nicht gefunden.", "Claude Code was not found.")
        case .notLoggedIn: return tr("Nicht angemeldet oder Anmeldung abgelaufen.", "Not signed in, or the sign-in has expired.")
        case .limitsUnavailable: return tr("Claude liefert gerade keine Nutzungsdaten.", "Claude isn’t providing usage data right now.")
        case .timeout: return tr("Claude Code hat nicht rechtzeitig geantwortet.", "Claude Code did not respond in time.")
        case .badResponse(let detail): return tr("Unerwartete Antwort: \(detail)", "Unexpected response: \(detail)")
        }
    }
}

/// Fragt die Nutzung über das installierte Claude Code ab.
/// Die App liest dabei selbst weder Session-Key noch Token.
enum UsageClient {
    static let requestID = "usage-1"

    static func findCLI() -> URL? {
        let fm = FileManager.default
        // CLAUDE_USAGE_CLI ist nur für Tests gedacht.
        if let override = ProcessInfo.processInfo.environment["CLAUDE_USAGE_CLI"] {
            return fm.isExecutableFile(atPath: override) ? URL(fileURLWithPath: override) : nil
        }
        let home = fm.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.local/bin/claude",
            "\(home)/.claude/local/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
        ]
        .first { fm.isExecutableFile(atPath: $0) }
        .map { URL(fileURLWithPath: $0) }
    }

    static func makeProcess(_ cli: URL, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = cli
        process.arguments = arguments
        // Fremde Claude-/API-Variablen würden sonst ein anderes Konto auswählen.
        var env = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC")
        }
        // Aus dem Finder gestartete Apps haben nur einen minimalen PATH (npm-Installationen brauchen node).
        let binDir = cli.deletingLastPathComponent().path
        env["PATH"] = "\(binDir):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        process.currentDirectoryURL = dataDirectory()
        return process
    }

    /// Eigener Ordner für den Verlauf. Claude Code startet auch hier, damit es keine Projektkonfiguration lädt.
    static func dataDirectory() -> URL {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment["CLAUDE_USAGE_DATA"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeNutzung", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        } catch {
            return fm.temporaryDirectory
        }
    }

    /// Blockiert, daher nur im Hintergrund aufrufen.
    static func fetch(timeout: TimeInterval = 30) throws -> UsageSnapshot {
        guard let cli = findCLI() else { throw UsageError.cliMissing }
        let process = makeProcess(cli, [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json",
            "--verbose", "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config",
        ])
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw UsageError.badResponse(error.localizedDescription) }

        let lock = NSLock()
        var timedOut = false
        let killer = DispatchWorkItem {
            lock.lock(); timedOut = true; lock.unlock()
            kill(process.processIdentifier, SIGKILL)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        defer {
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
            killer.cancel()
        }

        let request: [String: Any] = [
            "type": "control_request", "request_id": requestID,
            "request": ["subtype": "get_usage", "skip_behaviors": true] as [String: Any],
        ]
        var line = try JSONSerialization.data(withJSONObject: request)
        line.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: line)

        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let row = Data(buffer[buffer.startIndex..<newline])
                buffer = Data(buffer[buffer.index(after: newline)...])
                if let response = try controlResponse(in: row) { return try parse(response) }
            }
        }
        lock.lock(); defer { lock.unlock() }
        throw timedOut ? UsageError.timeout : UsageError.badResponse(
            tr("Claude Code wurde ohne Antwort beendet.", "Claude Code quit without responding."))
    }

    private static func controlResponse(in row: Data) throws -> [String: Any]? {
        guard let object = try? JSONSerialization.jsonObject(with: row) as? [String: Any],
              object["type"] as? String == "control_response",
              let outer = object["response"] as? [String: Any],
              outer["request_id"] as? String == requestID
        else { return nil }
        guard outer["subtype"] as? String == "success", let inner = outer["response"] as? [String: Any] else {
            throw UsageError.badResponse(outer["error"] as? String ?? tr("unbekannter Fehler", "unknown error"))
        }
        return inner
    }

    static func parse(_ response: [String: Any], now: Date = NetworkClock.now) throws -> UsageSnapshot {
        let plan = response["subscription_type"] as? String
        guard let limits = response["rate_limits"] as? [String: Any] else {
            throw plan == nil ? UsageError.notLoggedIn : UsageError.limitsUnavailable
        }
        var windows: [UsageWindow] = []
        func add(_ id: String, _ raw: Any?, model: String? = nil) {
            guard let raw = raw as? [String: Any], let percent = raw["utilization"] as? Double else { return }
            windows.append(UsageWindow(id: id, model: model, percent: percent,
                                       resetsAt: parseDate(raw["resets_at"] as? String)))
        }
        add("five_hour", limits["five_hour"])
        add("seven_day", limits["seven_day"])
        let scoped = limits["model_scoped"] as? [[String: Any]] ?? []
        for (index, model) in scoped.enumerated() {
            add("model_\(index)", model, model: model["display_name"] as? String)
        }
        for (key, name) in [("seven_day_opus", "Opus"), ("seven_day_sonnet", "Sonnet")]
        where !scoped.contains(where: { ($0["display_name"] as? String)?.contains(name) == true }) {
            add(key, limits[key], model: name)
        }
        if let extra = limits["extra_usage"] as? [String: Any], extra["is_enabled"] as? Bool == true {
            add("extra_usage", extra)
        }
        guard !windows.isEmpty else { throw UsageError.limitsUnavailable }
        return UsageSnapshot(plan: plan, windows: windows, fetchedAt: now)
    }

    static func parseDate(_ text: String?) -> Date? {
        guard let text else { return nil }
        // Sekundenbruchteile entfernen, deren Länge schwankt.
        let clean = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: clean)
    }
}
