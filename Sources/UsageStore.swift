//claude
import AppKit
import Combine

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var error: UsageError?
    @Published private(set) var isLoading = false
    @Published private(set) var isLoggingIn = false
    @Published private(set) var launchAtLogin = Autostart.isEnabled
    @Published private(set) var launchAtLoginError: String?

    @Published private(set) var history: [HistoryPoint] = []
    @Published private(set) var statistics: TokenStatistics?
    @Published private(set) var estimate: UsageEstimate?

    /// Wird nach jeder erfolgreichen Abfrage aufgerufen.
    var onSnapshot: ((UsageSnapshot) -> Void)?

    private let settings: Settings
    private var intervalObserver: AnyCancellable?
    private var isScanning = false
    private var timer: Timer?
    private var resetTimer: Timer?
    private var loginProcess: Process?
    private var loginInput: Pipe?

    init(settings: Settings, snapshot: UsageSnapshot? = nil, error: UsageError? = nil) {
        self.settings = settings
        self.snapshot = snapshot
        self.error = error
    }

    func start() {
        Autostart.repairPathIfNeeded()
        history = History.load()
        refresh()
        // Liefert sofort den aktuellen Wert und danach jede Änderung.
        intervalObserver = settings.$intervalMinutes.removeDuplicates().sink { [weak self] minutes in
            self?.schedule(minutes: minutes)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                // Kurz warten, bis das Netzwerk wieder da ist.
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self?.refresh()
            }
        }
    }

    private func schedule(minutes: Int) {
        timer?.invalidate()
        let timer = Timer(timeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Sonst stünde nach einem Reset bis zur nächsten Abfrage noch der alte Wert da.
    /// Der Server braucht einen Moment, bis er den neuen Stand liefert.
    private func scheduleAfterReset(_ snapshot: UsageSnapshot) {
        resetTimer?.invalidate()
        guard let reset = snapshot.windows.compactMap(\.resetsAt).filter({ $0 > Date() }).min() else { return }
        let timer = Timer(fire: reset.addingTimeInterval(60), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        resetTimer = timer
    }

    /// Höchstens einmal pro Minute, da dabei alle Protokolle gelesen werden.
    func refreshStatistics() {
        if let statistics, Date().timeIntervalSince(statistics.scannedAt) < 60 { return }
        guard !isScanning else { return }
        isScanning = true
        Task {
            let points = history
            let (scanned, estimated) = await Task.detached(priority: .userInitiated) {
                let scanned = TokenStatistics.scan()
                return (scanned, UsageEstimate(history: points, entries: scanned.entries))
            }.value
            statistics = scanned
            estimate = estimated
            isScanning = false
        }
    }

    func loadForPreview() {
        history = History.load()
        let scanned = TokenStatistics.scan()
        statistics = scanned
        estimate = UsageEstimate(history: history, entries: scanned.entries)
    }

    var needsAttention: Bool { error == .notLoggedIn || error == .cliMissing }

    /// Das Limit, das in der Menüleiste steht.
    var menuWindow: UsageWindow? {
        let week = snapshot?.windows.first { $0.id == "seven_day" }
        switch settings.menuSource {
        case .session: return snapshot?.session
        case .week: return week
        case .higher: return [snapshot?.session, week].compactMap { $0 }.max { $0.percent < $1.percent }
        }
    }

    var menuTitle: String {
        guard !needsAttention else { return "Anmelden" }
        var parts: [String] = []
        if settings.menuContent != .symbol { parts.append(menuWindow.map { "\(Int($0.percent.rounded())) %" } ?? "–") }
        if settings.showCountdown, let time = menuWindow?.resetsAt.flatMap({ countdown(to: $0) }) { parts.append(time) }
        return parts.joined(separator: " · ")
    }

    func refreshIfStale() {
        if let snapshot, error == nil, Date().timeIntervalSince(snapshot.fetchedAt) < 60 { return }
        refresh()
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try UsageClient.fetch() }
            }.value
            isLoading = false
            switch result {
            case .success(let new):
                snapshot = new
                history = History.append(new, to: history)
                scheduleAfterReset(new)
                onSnapshot?(new)
                error = nil
            case .failure(let failure):
                // Alte Werte bleiben stehen, die Oberfläche zeigt den Fehler dazu an.
                error = failure as? UsageError ?? .badResponse(failure.localizedDescription)
                if error == .notLoggedIn { snapshot = nil }
            }
        }
    }

    /// Startet die offizielle Browser-Anmeldung von Claude Code.
    func login() {
        guard loginProcess == nil else { return }
        guard let cli = UsageClient.findCLI() else { error = .cliMissing; return }
        let process = UsageClient.makeProcess(cli, ["auth", "login", "--claudeai"])
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                self?.loginProcess = nil
                self?.loginInput = nil
                self?.isLoggingIn = false
                self?.refresh()
            }
        }
        do {
            try process.run()
            loginProcess = process
            loginInput = input
            isLoggingIn = true
        } catch {
            self.error = .badResponse(error.localizedDescription)
        }
    }

    func cancelLogin() { loginProcess?.terminate() }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try Autostart.set(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = Autostart.isEnabled
    }
}
