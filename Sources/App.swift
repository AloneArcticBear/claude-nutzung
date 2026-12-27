//claude
import AppKit
import Combine
import SwiftUI

@main
enum Main {
    @MainActor
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments
        if args.contains("--dump") { exit(dump()) }
        if args.contains("--stats") { exit(stats()) }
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
        let result = StatisticsResult.load(history: History.load(), sync: Settings().syncEnabled)
        let statistics = result.statistics
        result.others.forEach { print("Anderer Mac: \($0.name), \($0.updated)") }
        if let problem = result.syncError { print("Abgleich: \(problem)") }
        print("Dauer: \(Date().timeIntervalSince(start)) s, Antworten: \(statistics.entries.count)")
        statistics.days(30).filter { $0.tokens > 0 }.forEach { print("\($0.day): \($0.tokens)") }
        statistics.models(30).forEach { print("\($0.name): \($0.tokens)") }
        statistics.projects(30).forEach { print("Projekt \($0.name): \($0.tokens)") }
        statistics.devices(30).forEach { print("Mac \($0.name): \($0.tokens)") }
        let estimate = result.estimate
        let share = estimate.share(from: Date().addingTimeInterval(-30 * 86_400))
        print("Schätzung: Abschnitte \(estimate.segments), außerhalb \(share.map { "\($0.externalPercent) % (\($0.external))" } ?? "zu wenig Daten")")
        return 0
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
        let store: UsageStore
        do { store = UsageStore(settings: settings, snapshot: try UsageClient.fetch(timeout: 10)) } catch {
            store = UsageStore(settings: settings, error: error as? UsageError)
        }
        store.loadForPreview()
        let state = ViewState(tab: tab)
        let range = UserDefaults.standard.integer(forKey: "previewRange")
        if range > 0 { state.range = range }
        if let page = UserDefaults.standard.string(forKey: "previewPage").flatMap(StatisticsPage.init) { state.page = page }
        let view = NSHostingView(rootView: UsageView(
            store: store, settings: settings, notifier: Notifier(settings: settings), state: state)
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
    private let popover = NSPopover()
    private var minuteTimer: Timer?
    private var notificationObserver: AnyCancellable?
    private var statusItem: NSStatusItem?
    private var observer: AnyCancellable?
    private var shownState = ""
    private var closeMonitors: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        statusItem = item

        let controller = NSHostingController(rootView: UsageView(
            store: store, settings: settings, notifier: notifier, state: ViewState()))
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

        store.onSnapshot = { [weak self] in self?.notifier.handle($0) }
        notificationObserver = settings.$warnEnabled.combineLatest(settings.$announceReset)
            .map { $0 || $1 }.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.notifier.activate() } }

        // Hält die Restzeit in der Menüleiste aktuell.
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateAppearance() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
        store.start()
    }

    private func updateAppearance() {
        guard let button = statusItem?.button else { return }
        let percent = store.menuWindow?.percent ?? 0
        let text = store.menuTitle
        // Nur bei echten Änderungen neu zeichnen.
        let state = "\(text)|\(percent)|\(settings.symbol)|\(settings.colorMode)|\(settings.tintSymbol)|\(settings.tintPercent)|\(settings.menuContent)|\(settings.appearance)"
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
        button.toolTip = store.menuWindow.map { "\($0.title): \(Int($0.percent.rounded())) %" } ?? "Claude-Nutzung"
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            closePopover()
        } else {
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
