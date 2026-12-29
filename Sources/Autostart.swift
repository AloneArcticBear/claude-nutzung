//claude
import Foundation

/// Autostart über einen LaunchAgent des Benutzers.
/// SMAppService ist hier unzuverlässig: Die App ist nur ad hoc signiert, und die Eintragung
/// scheitert, wenn der Systemdienst backgroundtaskmanagementd hängt.
enum Autostart {
    static let label = "local.claude-nutzung.autostart"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    static func set(_ enabled: Bool) throws {
        if enabled {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": arguments,
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua",
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: plistURL, options: .atomic)
        } else if isEnabled {
            try FileManager.default.removeItem(at: plistURL)
        }
    }

    /// Wurde die App verschoben, zeigt der Eintrag noch auf den alten Ort.
    static func repairPathIfNeeded() {
        // Testläufe mit eigenen Daten dürfen den echten Eintrag nicht auf sich umbiegen.
        guard isEnabled, ProcessInfo.processInfo.environment["CLAUDE_USAGE_DATA"] == nil else { return }
        let stored = NSDictionary(contentsOf: plistURL)?["ProgramArguments"] as? [String]
        if stored != arguments { try? set(true) }
    }

    /// "open" startet die App nicht doppelt, falls sie schon läuft.
    private static var arguments: [String] { ["/usr/bin/open", Bundle.main.bundlePath] }
}
