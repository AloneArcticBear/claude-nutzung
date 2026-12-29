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

    /// Eigene Messwerte, Lücken mit denen anderer Macs gefüllt.
    @Published private(set) var history: [HistoryPoint] = []
    private var ownHistory: [HistoryPoint] = [] { didSet { fillHistory() } }
    private var sharedHistory: [[HistoryPoint]] = [] { didSet { fillHistory() } }
    @Published private(set) var otherAccounts: Set<String> = []
    @Published private(set) var statistics: TokenStatistics?
    @Published private(set) var longTerm: LongTerm?
    @Published private(set) var estimate: UsageEstimate?
    @Published private(set) var otherDevices: [CloudSync.Device] = []
    @Published private(set) var syncError: String?
    /// Um wie viele Sekunden die Mac-Uhr vorgeht, nil ohne Internetzeit.
    @Published private(set) var macDeviation: TimeInterval?
    private var nextClockSync = 0.0
    private var clockLog = ClockLog.load()
    private var nextClockSave = 0.0

    /// Wird nach jeder erfolgreichen Abfrage aufgerufen.
    var onSnapshot: ((UsageSnapshot) -> Void)?

    private let settings: Settings
    private var intervalObserver: AnyCancellable?
    private var syncObserver: AnyCancellable?
    private var folderObserver: AnyCancellable?
    private var clockObserver: AnyCancellable?
    private var syncTimer: Timer?
    private var isScanning = false
    private var needsRescan = false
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
        ownHistory = History.load()
        clockObserver = settings.$networkTime.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor in
                self?.nextClockSync = 0
                self?.syncClockIfDue()
                self?.refreshStatistics(force: true)
            }
        }
        syncClockIfDue()
        refresh()
        startSync()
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
                self?.nextClockSync = 0
                self?.syncClockIfDue()
                self?.refresh()
            }
        }
    }

    /// Stündlich, nach einem Fehler nach fünf Minuten wieder.
    func syncClockIfDue() {
        guard settings.networkTime else { return }
        // Zeigt auch, wenn jemand die Mac-Uhr zwischendurch verstellt.
        if let deviation = NetworkClock.macDeviation, abs(deviation - (macDeviation ?? 0)) >= 1 { macDeviation = deviation }
        recordClock()
        guard NetworkClock.counter() >= nextClockSync else { return }
        nextClockSync = NetworkClock.counter() + 300
        Task {
            if await NetworkClock.sync() { nextClockSync = NetworkClock.counter() + 3600 }
            macDeviation = NetworkClock.macDeviation
            recordClock()
        }
    }

    /// Merkt sich falsch gehende Zeiträume und wertet die Protokolle dann neu aus.
    private func recordClock() {
        guard let deviation = NetworkClock.macDeviation else { return }
        let hasChanged = clockLog.record(deviation, now: NetworkClock.now)
        guard hasChanged || NetworkClock.counter() >= nextClockSave else { return }
        nextClockSave = NetworkClock.counter() + 300
        clockLog.save()
        if hasChanged { refreshStatistics(force: true) }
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
        guard let reset = snapshot.windows.compactMap(\.resetsAt).filter({ $0 > NetworkClock.now }).min() else { return }
        let timer = Timer(timeInterval: reset.timeIntervalSince(NetworkClock.now) + 60, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        resetTimer = timer
    }

    /// Höchstens einmal pro Minute, da dabei alle Protokolle gelesen werden.
    func refreshStatistics(force: Bool = false) {
        if !force, let statistics, NetworkClock.now.timeIntervalSince(statistics.scannedAt) < 60 { return }
        guard !isScanning else {
            if force { needsRescan = true }
            return
        }
        isScanning = true
        Task {
            let points = ownHistory
            let sync = settings.syncEnabled, folder = settings.syncFolder
            apply(await Task.detached(priority: .utility) {
                StatisticsResult.load(history: points, sync: sync, folder: folder)
            }.value)
            isScanning = false
            if needsRescan {
                needsRescan = false
                refreshStatistics(force: true)
            }
        }
    }

    /// Auch ohne geöffnetes Fenster regelmäßig auswerten, sonst fehlten später Tage in der Langzeit-Statistik.
    func refreshStatisticsIfOld() {
        if let statistics, NetworkClock.now.timeIntervalSince(statistics.scannedAt) < 6 * 3600 { return }
        refreshStatistics()
    }

    func loadForPreview() {
        ownHistory = History.load()
        apply(StatisticsResult.load(history: ownHistory, sync: settings.syncEnabled, folder: settings.syncFolder))
    }

    private func apply(_ result: StatisticsResult) {
        statistics = result.statistics
        longTerm = result.longTerm
        estimate = result.estimate
        otherDevices = result.others
        syncError = result.syncError
        otherAccounts = result.otherAccounts
        if sharedHistory != result.sharedHistory { sharedHistory = result.sharedHistory }
    }

    private func fillHistory() { history = ownHistory.filled(with: sharedHistory, now: NetworkClock.now) }

    /// Gleicht auch ab, wenn das Fenster geschlossen bleibt.
    private func startSync() {
        folderObserver = settings.$syncFolder.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshStatistics(force: true) }
        }
        syncObserver = settings.$syncEnabled.removeDuplicates().sink { [weak self] enabled in
            guard let self else { return }
            syncTimer?.invalidate()
            syncTimer = nil
            // Der neue Wert steht erst nach diesem Aufruf in den Einstellungen.
            Task { @MainActor in
                if enabled || self.statistics != nil { self.refreshStatistics(force: true) }
            }
            guard enabled else { return }
            let timer = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refreshStatistics() }
            }
            timer.tolerance = 60
            RunLoop.main.add(timer, forMode: .common)
            syncTimer = timer
        }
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
        guard !needsAttention else { return tr("Anmelden", "Sign in") }
        var parts: [String] = []
        if settings.menuContent != .symbol { parts.append(menuWindow.map { percentText($0.percent) } ?? "–") }
        if settings.showCountdown, let time = menuWindow?.resetsAt.flatMap({ countdown(to: $0) }) { parts.append(time) }
        return parts.joined(separator: " · ")
    }

    func refreshIfStale() {
        if let snapshot, error == nil, NetworkClock.now.timeIntervalSince(snapshot.fetchedAt) < 60 { return }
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
                let isNew = !ownHistory.contains { $0.weekReset != nil }
                ownHistory = History.append(new, to: ownHistory)
                // Erst jetzt ist das Konto bekannt und der Verlauf kann geteilt werden.
                if isNew, settings.syncEnabled { refreshStatistics(force: true) }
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
