//claude
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@main
enum Main {
    @MainActor
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        if args.contains("--dump") { exit(dump()) }
        if args.contains("--stats") { exit(stats()) }
        if args.contains("--notify") { exit(notify()) }
        if args.contains("--update") { exit(update()) }
        if args.contains("--install-update") { exit(installUpdate()) }
        if args.contains("--time") { exit(time()) }
        if let index = args.firstIndex(of: "--autostart") {
            exit(autostart(args.count > index + 1 ? args[index + 1] : "status"))
        }
        if let index = args.firstIndex(of: "--snapshot"), args.count > index + 1 {
            let tab = args.count > index + 2 ? Tab(rawValue: args[index + 2]) : nil
            exit(renderPreview(to: args[index + 1], tab: tab ?? .limits))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Diagnose: gibt die Nutzung im Terminal aus.
    private static func dump() -> Int32 {
        do {
            let usage = try UsageClient.fetch(timeout: 10)
            print("Plan: \(usage.plan ?? "?")")
            for window in usage.windows {
                print("\(window.title): \(window.percent) %, Reset: \(window.resetsAt.map { "\($0)" } ?? "-")")
            }
            return 0
        } catch {
            print("Fehler: \(error.localizedDescription)")
            return 1
        }
    }

    /// Diagnose: Token-Statistik der letzten 30 Tage.
    @MainActor
    private static func stats() -> Int32 {
        let start = Date()
        let settings = Settings()
        let result = StatisticsResult.load(history: History.load(), sync: settings.syncEnabled, folder: settings.syncFolder)
        let statistics = result.statistics
        result.others.forEach { print("Anderer Mac: \($0.name), \($0.updated)") }
        if let problem = result.syncError { print("Abgleich: \(problem)") }
        print("Dauer: \(Date().timeIntervalSince(start)) s, Antworten: \(statistics.entries.count)")
        statistics.days(30).filter { $0.tokens > 0 }.forEach { print("\($0.day): \($0.tokens)") }
        statistics.models(30).forEach { print("\($0.name): \($0.tokens)") }
        statistics.projects(30).forEach { print("Projekt \($0.name): \($0.tokens)") }
        statistics.devices(30).forEach { print("Mac \($0.name): \($0.tokens)") }
        result.longTerm.months().forEach { print("Monat \($0.name): \($0.tokens), \(dollars($0.cost))") }
        print("Vergleich: \(result.longTerm.comparison() ?? "-"), \(result.longTerm.coverageNote() ?? "vollständig")")
        print("Gegenwert 30 Tage: \(dollars(statistics.cost(30)))")
        let sunday = Calendar.current.nextDate(after: NetworkClock.now, matching: DateComponents(hour: 18, weekday: 1), matchingPolicy: .nextTime)!
        print("Rückblick: \(WeeklyReview.message(entries: statistics.entries, scheduled: sunday, now: NetworkClock.now)?.body ?? "-")")
        let estimate = result.estimate
        let share = estimate.share(from: NetworkClock.now.addingTimeInterval(-30 * 86_400))
        print("Schätzung: Abschnitte \(estimate.segments), außerhalb \(share.map { "\($0.externalPercent) % (\($0.external))" } ?? "zu wenig Daten")")
        return 0
    }

    /// Diagnose: verschickt die Testmitteilung ohne Fenster.
    @MainActor
    private static func notify() -> Int32 {
        let notifier = Notifier(settings: Settings())
        notifier.sendTest()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        print(notifier.problem ?? "Verschickt")
        return notifier.problem == nil ? 0 : 1
    }

    /// Diagnose: fragt GitHub nach der neuesten Version.
    private static func update() -> Int32 {
        let done = DispatchSemaphore(value: 0)
        var text = ""
        Task.detached {
            do {
                let version = try await UpdateCheck.fetchReleases()[0].version
                let isNewer = UpdateCheck.isNewer(version, than: UpdateCheck.currentVersion)
                text = "Installiert: \(UpdateCheck.currentVersion), neueste: \(version)\(isNewer ? " (neuer)" : "")"
            } catch { text = "Fehler: \(error.localizedDescription)" }
            done.signal()
        }
        done.wait()
        print(text)
        return 0
    }

    /// Diagnose: sucht einmal nach einer neueren Version und installiert sie.
    @MainActor
    private static func installUpdate() -> Int32 {
        let updater = Updater(settings: Settings()), old = UpdateCheck.currentVersion
        updater.finish = {
            print("Aktualisiert: \(old) → \($0)")
            exit(0)
        }
        updater.install()
        while updater.isBusy { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        if case .installFailed(let problem) = updater.status {
            print("Fehler: \(problem)")
            return 1
        }
        print("Installiert: \(old), keine neuere Version")
        return 0
    }

    /// Diagnose: vergleicht die Mac-Uhr mit der Internetzeit.
    private static func time() -> Int32 {
        let isSynced = waitForClock()
        print(isSynced ? "Internetzeit: \(NetworkClock.now), Mac-Uhr geht \(NetworkClock.macDeviation ?? 0) s vor" : "Internetzeit nicht erreichbar")
        return isSynced ? 0 : 1
    }

    private static func waitForClock() -> Bool {
        let done = DispatchSemaphore(value: 0)
        var isSynced = false
        Task.detached {
            isSynced = await NetworkClock.sync()
            done.signal()
        }
        done.wait()
        return isSynced
    }

    /// Diagnose: Autostart mit "on", "off" oder "status" prüfen.
    private static func autostart(_ command: String) -> Int32 {
        do {
            if command == "on" { try Autostart.set(true) }
            if command == "off" { try Autostart.set(false) }
        } catch {
            print("Fehler: \(error.localizedDescription)")
            return 1
        }
        print("Autostart: \(Autostart.isEnabled ? "an" : "aus")")
        return 0
    }

    /// Diagnose: rendert eine Ansicht als PNG. Einstellungen lassen sich per "-colorMode violet" usw. übergeben.
    @MainActor
    private static func renderPreview(to path: String, tab: Tab) -> Int32 {
        _ = NSApplication.shared
        let settings = Settings()
        if ProcessInfo.processInfo.environment["CLAUDE_USAGE_TIME_SERVER"] != nil { _ = waitForClock() }
        let store: UsageStore
        do { store = UsageStore(settings: settings, snapshot: try UsageClient.fetch(timeout: 10)) } catch {
            store = UsageStore(settings: settings, error: error as? UsageError)
        }
        store.loadForPreview()
        let state = ViewState(tab: tab)
        if let range = UserDefaults.standard.string(forKey: "previewRange").flatMap(Int.init) { state.range = range }
        if let page = UserDefaults.standard.string(forKey: "previewPage").flatMap(StatisticsPage.init) { state.page = page }
        if let page = UserDefaults.standard.string(forKey: "previewPage").flatMap(SettingsPage.init) { state.settingsPage = page }
        state.clickedTime = (UserDefaults.standard.object(forKey: "previewClick") as? String).flatMap(Double.init).map { NetworkClock.now.addingTimeInterval(-$0 * 3600) }
        state.showsIdeas = UserDefaults.standard.bool(forKey: "previewIdeas")
        state.showsChangelog = UserDefaults.standard.bool(forKey: "previewChangelog")
        state.editedIdea = UserDefaults.standard.object(forKey: "previewEdit") == nil ? nil : UserDefaults.standard.integer(forKey: "previewEdit")
        let view = NSHostingView(rootView: UsageView(
            store: store, settings: settings, notifier: Notifier(settings: settings), updater: Updater(settings: settings), state: state)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = settings.appearance.nsAppearance ?? NSAppearance(named: .aqua)
        window.contentView = view
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: path))) != nil else { return 1 }
        return 0
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private lazy var store = UsageStore(settings: settings)
    private lazy var notifier = Notifier(settings: settings)
    private lazy var updater = Updater(settings: settings)
    private let viewState = ViewState()
    private let popover = NSPopover()
    private var minuteTimer: Timer?
    private var observers: Set<AnyCancellable> = []
    private var statusItem: NSStatusItem?
    private var observer: AnyCancellable?
    private var shownState = ""
    private var closeMonitors: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item

        NSApp.mainMenu = Self.editMenu()
        let controller = NSHostingController(rootView: UsageView(
            store: store, settings: settings, notifier: notifier, updater: updater, state: viewState))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        // Nicht .transient: Sonst schließt sich das Fenster, sobald eine andere App
        // (z. B. ein Fenstermanager) kurz den Fokus holt.
        popover.behavior = .applicationDefined

        // objectWillChange kommt vor der Änderung, daher erst im nächsten Durchlauf lesen.
        observer = store.objectWillChange.merge(with: settings.objectWillChange).receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.updateAppearance() }
        }
        updateAppearance()

        store.onSnapshot = { [weak self] in
            guard let self else { return }
            notifier.handle($0, history: store.history)
        }
        settings.objectWillChange.receive(on: RunLoop.main).prepend(())
            .compactMap { [weak self] in MainActor.assumeIsolated { self?.settings.wantsNotifications } }.removeDuplicates()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.notifier.activate() } }
            .store(in: &observers)

        HotKey.shared.action = { [weak self] in self?.togglePopover() }
        settings.$shortcut.removeDuplicates().sink { [weak self] shortcut in
            MainActor.assumeIsolated { self?.viewState.shortcutFailed = !HotKey.shared.register(shortcut) }
        }.store(in: &observers)
        Installer.cleanUp()
        updater.canRestart = { [weak self] in
            guard let self else { return false }
            return !popover.isShown && NSApp.modalWindow == nil && !store.isLoggingIn
        }
        viewState.exportCSV = { [weak self] in self?.exportCSV() }
        viewState.chooseSyncFolder = { [weak self] in self?.chooseSyncFolder() }

        // Hält die Restzeit in der Menüleiste aktuell und erledigt, was nur ab und zu fällig ist.
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
        store.start()
    }

    private func tick() {
        store.syncClockIfDue()
        updateAppearance()
        store.refreshStatisticsIfOld()
        updater.checkIfDue()
        sendWeeklyReviewIfDue()
    }

    private func sendWeeklyReviewIfDue() {
        let defaults = UserDefaults.standard, key = "lastWeeklyReview", now = NetworkClock.now
        guard settings.weeklyReview, notifier.isAuthorized, let scheduled = WeeklyReview.due(now: now, last: defaults.object(forKey: key) as? Date)
        else { return }
        // Erst mit frischen Zahlen verschicken, spätestens beim nächsten Durchlauf liegen sie vor.
        store.refreshStatistics()
        guard let statistics = store.statistics, statistics.scannedAt >= scheduled,
              now.timeIntervalSince(statistics.scannedAt) < 300 else { return }
        defaults.set(scheduled, forKey: key)
        WeeklyReview.message(entries: statistics.entries, scheduled: scheduled, now: now).map(notifier.send)
    }

    /// Unsichtbar, aber nötig: Ohne dieses Menü gehen ⌘C, ⌘V und Co. in Textfeldern nicht.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem(), main = NSMenu()
        item.submenu = edit
        main.addItem(item)
        return main
    }

    private func exportCSV() {
        guard let longTerm = store.longTerm else { return }
        closePopover()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = tr("Claude-Nutzung", "Claude usage") + " \(DayArchive.name(of: NetworkClock.now)).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(longTerm.csv().utf8).write(to: url, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func chooseSyncFolder() {
        closePopover()
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Auswählen", "Choose")
        panel.message = tr("Wähle auf jedem Mac denselben Ordner, zum Beispiel in Google Drive, Dropbox oder auf einem Netzlaufwerk.",
                           "Choose the same folder on every Mac, for example in Google Drive, Dropbox or on a network drive.")
        let clouds = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        let hasClouds = (try? FileManager.default.contentsOfDirectory(at: clouds, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))?.isEmpty == false
        panel.directoryURL = !settings.syncFolder.isEmpty ? URL(fileURLWithPath: settings.syncFolder)
            : hasClouds ? clouds : FileManager.default.homeDirectoryForCurrentUser
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try CloudSync.prepare(url.path)
                settings.syncFolder = url.path
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        // Zurück zu den Optionen, damit man das Ergebnis sieht. Das Schließen von vorhin ist erst kurz nach dem Dialog fertig.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
            if !popover.isShown { togglePopover() }
            viewState.tab = .settings
        }
    }

    private func updateAppearance() {
        guard let button = statusItem?.button else { return }
        let percent = store.menuWindow?.percent ?? 0
        let text = store.menuTitle
        // Nur bei echten Änderungen neu zeichnen.
        let state = "\(text)|\(percent)|\(settings.symbol)|\(settings.colorMode)|\(settings.tintSymbol)|\(settings.tintPercent)|\(settings.menuContent)|\(settings.appearance)|\(Language.active)"
        guard state != shownState else { return }
        shownState = state
        popover.appearance = settings.appearance.nsAppearance
        let tint = settings.tintSymbol ? settings.colorMode.color(percent: percent, forText: true) : nil
        let showsSymbol = settings.menuContent != .percent
        let showsText = !text.isEmpty
        button.image = showsSymbol ? settings.symbol.image(percent: percent, tint: tint) : nil
        let title = showsText ? (showsSymbol ? " " : "") + text : ""
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuBarFont(ofSize: 0)]
        if settings.tintPercent, !store.needsAttention, store.menuWindow != nil {
            // Immer nach Verbrauch, auch wenn für den Rest eine feste Farbe gewählt ist.
            attributes[.foregroundColor] = UsageGradient.color(percent, forText: true)
        }
        button.attributedTitle = NSAttributedString(string: title, attributes: attributes)
        button.imagePosition = !showsSymbol ? .noImage : showsText ? .imageLeading : .imageOnly
        button.toolTip = store.menuWindow.map { "\($0.title): \(percentText($0.percent))" } ?? tr("Claude-Nutzung", "Claude usage")
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            // Beim Öffnen immer mit der Übersicht beginnen.
            viewState.tab = .limits
            store.refreshIfStale()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            startCloseMonitors()
        }
    }

    /// Schließt bei Klicks in andere Apps und mit Esc.
    private func startCloseMonitors() {
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                // Klicks auf das eigene Symbol erledigt togglePopover.
                guard let self, self.statusItem?.button?.window?.frame.contains(NSEvent.mouseLocation) != true else { return }
                self.closePopover()
            }
        }
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated { self?.closePopover() }
            return nil
        }
        closeMonitors = [outside, escape].compactMap { $0 }
    }

    private func closePopover() {
        popover.close()
        closeMonitors.forEach(NSEvent.removeMonitor)
        closeMonitors = []
    }
}
