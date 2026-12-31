//claude
import AppKit
import Charts
import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case limits, statistics, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .limits: return tr("Limits", "Limits")
        case .statistics: return tr("Statistik", "Statistics")
        case .settings: return tr("Optionen", "Options")
        }
    }
}

enum StatisticsPage: String, CaseIterable, Identifiable {
    case overview, tokens, projects, times
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return tr("Verlauf", "History")
        case .tokens: return tr("Tokens", "Tokens")
        case .projects: return tr("Projekte", "Projects")
        case .times: return tr("Zeiten", "Times")
        }
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case display, notifications, general
    var id: String { rawValue }
    var title: String {
        switch self {
        case .display: return tr("Anzeige", "Display")
        case .notifications: return tr("Mitteilungen", "Notifications")
        case .general: return tr("Allgemein", "General")
        }
    }
}

/// Zustand der Oberfläche. @State ist ein Makro, das den reinen Command Line Tools fehlt.
@MainActor
final class ViewState: ObservableObject {
    /// Ein Klick auf einen Reiter führt auch aus der Änderungsliste heraus.
    @Published var tab: Tab {
        didSet {
            showsChangelog = false
            clickedTime = nil
        }
    }
    @Published var page: StatisticsPage = .overview
    /// Tage, 0 steht für die Monatsansicht.
    @Published var range = 7
    @Published var historyHours: Int {
        didSet {
            UserDefaults.standard.set(historyHours, forKey: "historyHours")
            selectedTime = nil
            clickedTime = nil
        }
    }
    @Published var settingsPage: SettingsPage = .display
    @Published var shortcutFailed = false
    @Published var showsIdeas = false
    @Published var copiedIdea: Int?
    @Published var editedIdea: Int?
    @Published var confirmsIdeaReset = false
    @Published var hoveredCell: [Int]?
    @Published var selectedDay: Date?
    @Published var selectedTime: Date?
    /// Angeklickte Stelle im Verlauf, zu der die Ursache zu sehen ist.
    @Published var clickedTime: Date?
    @Published var selectedMonth: String?
    /// Name des Macs, dessen Statistik zu sehen ist. nil steht für alle.
    @Published var mac: String?
    @Published var showsChangelog = false
    /// Version vor der letzten Aktualisierung, bis der Hinweis weggeklickt ist.
    @Published var updatedFrom: String? = UserDefaults.standard.string(forKey: "updatedFrom")
    var exportCSV: () -> Void = {}
    var chooseSyncFolder: () -> Void = {}

    init(tab: Tab = .limits) {
        self.tab = tab
        let hours = UserDefaults.standard.integer(forKey: "historyHours")
        historyHours = LinePoint.spans.contains(hours) ? hours : 24
    }
}

struct UsageView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: Settings
    @ObservedObject var notifier: Notifier
    @ObservedObject var updater: Updater
    @ObservedObject var state: ViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("Claude-Nutzung", "Claude usage")).font(.headline)
                Spacer()
                if let plan = store.snapshot?.plan {
                    Text(plan.capitalized).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker(tr("Ansicht", "View"), selection: $state.tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if state.showsChangelog { ChangelogView(updater: updater, state: state) } else { switch state.tab {
            case .limits: limits
            case .statistics: StatisticsView(store: store, state: state, color: Color(nsColor: settings.colorMode.base),
                                              showsGradient: settings.colorMode == .traffic)
            case .settings: SettingsView(store: store, settings: settings, notifier: notifier, updater: updater, state: state)
            } }
            Divider()
            footer
        }
        // Linksbündig, damit ein zu breites Element nicht den ganzen Inhalt verschiebt.
        .frame(width: 308, alignment: .leading)
        .padding(16)
        // Beim Sprachwechsel alles neu aufbauen.
        .id(Language.active)
    }

    @ViewBuilder
    private var limits: some View {
        if let snapshot = store.snapshot {
            ForEach(snapshot.windows) { window in
                WindowRow(window: window, mode: settings.colorMode,
                          forecast: Forecast.make(for: window, history: store.history, now: snapshot.fetchedAt))
            }
        } else if store.error == nil {
            Text(tr("Wird geladen …", "Loading …")).foregroundStyle(.secondary)
        }
        if store.snapshot != nil { ideas }
        if let error = store.error { errorSection(error) }
        if let version = updater.available {
            updateHint(tr("Version \(version) ist da", "Version \(version) is available"), "arrow.down.circle")
        } else if let old = state.updatedFrom, UpdateCheck.isNewer(UpdateCheck.currentVersion, than: old) {
            updateHint(tr("Aktualisiert auf Version \(UpdateCheck.currentVersion)", "Updated to version \(UpdateCheck.currentVersion)"), "checkmark.circle")
        }
    }

    private func updateHint(_ title: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.callout).fontWeight(.medium)
            HStack {
                if updater.available != nil {
                    InstallButton(updater: updater)
                } else {
                    Button(tr("Ausblenden", "Dismiss")) {
                        state.updatedFrom = nil
                        UserDefaults.standard.removeObject(forKey: "updatedFrom")
                    }
                }
                Button(tr("Was ist neu?", "What’s new?")) { state.showsChangelog = true }
            }
            .controlSize(.small)
            if case .installFailed(let reason) = updater.status { UpdateProblem(reason: reason) }
        }
    }

    /// Aufträge zum Kopieren, damit übriges Limit nicht verfällt.
    private var ideas: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                state.showsIdeas.toggle()
                state.copiedIdea = nil
                state.confirmsIdeaReset = false
            } label: {
                HStack(spacing: 5) {
                    Text(tr("Restlimit nutzen", "Use up what’s left")).fontWeight(.medium)
                    Image(systemName: state.showsIdeas ? "chevron.up" : "chevron.down").font(.caption)
                    Spacer()
                    if !state.showsIdeas, case .now? = advice {
                        Text(tr("Lohnt sich jetzt", "Worth it now")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if state.showsIdeas {
                if let advice {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(advice.title(now: NetworkClock.now), systemImage: "lightbulb").fontWeight(.medium)
                        Text(advice.reason).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let text = leftover {
                    Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let id = state.editedIdea, let idea = settings.ideas.first(where: { $0.id == id }) {
                    editor(idea)
                } else {
                    ideaList
                }
            }
        }
    }

    @ViewBuilder
    private var ideaList: some View {
        // Viele eigene Aufträge sollen das Fenster nicht über den Bildschirm hinaus verlängern.
        if settings.ideas.count > 8 {
            ScrollView { ideaRows.padding(.trailing, 12) }.frame(height: 210)
        } else {
            ideaRows
        }
        if state.confirmsIdeaReset {
            Text(tr("Deine eigenen Aufträge durch die mitgelieferten ersetzen?", "Replace your own tasks with the built-in ones?"))
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(tr("Ersetzen", "Replace")) {
                    settings.resetIdeas()
                    state.confirmsIdeaReset = false
                }
                Button(tr("Abbrechen", "Cancel")) { state.confirmsIdeaReset = false }
            }
            .controlSize(.small)
        } else {
            HStack {
                Button(tr("Auftrag hinzufügen", "Add a task")) { state.editedIdea = settings.addIdea() }
                if settings.hasOwnIdeas {
                    Button(tr("Zurücksetzen", "Reset")) { state.confirmsIdeaReset = true }
                }
            }
            .controlSize(.small)
        }
        Text(tr("Ein Klick kopiert den Auftrag. Füge ihn dann in Claude Code in deinem Projekt ein.",
                "Click to copy a task, then paste it into Claude Code in your project."))
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var ideaRows: some View {
        VStack(spacing: 6) {
            ForEach(settings.ideas) { idea in
                HStack(spacing: 10) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(idea.prompt, forType: .string)
                        state.copiedIdea = idea.id
                    } label: {
                        HStack {
                            Text(idea.title.isEmpty ? tr("Ohne Titel", "Untitled") : idea.title).lineLimit(1)
                            Spacer()
                            if state.copiedIdea == idea.id { Text(tr("Kopiert", "Copied")).foregroundStyle(.secondary) }
                            Image(systemName: state.copiedIdea == idea.id ? "checkmark" : "doc.on.doc").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(idea.prompt.isEmpty)
                    .help(idea.prompt)
                    Button {
                        state.copiedIdea = nil
                        state.confirmsIdeaReset = false
                        state.editedIdea = idea.id
                    } label: {
                        Image(systemName: "pencil").foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .help(tr("Bearbeiten", "Edit"))
                    .accessibilityLabel(tr("Bearbeiten", "Edit") + ": " + idea.title)
                }
                .buttonStyle(.plain)
                .font(.callout)
                .padding(.vertical, 2)
            }
        }
    }

    /// Speichert bei jedem Tastendruck, denn ein Klick daneben schließt das Fenster.
    private func editor(_ idea: Leftover.Idea) -> some View {
        func text(_ key: WritableKeyPath<Leftover.Idea, String>) -> Binding<String> {
            Binding {
                settings.ideas.first { $0.id == idea.id }?[keyPath: key] ?? ""
            } set: { value in
                guard let index = settings.ideas.firstIndex(where: { $0.id == idea.id }) else { return }
                settings.ideas[index][keyPath: key] = value
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            TextField(tr("Titel", "Title"), text: text(\.title)).textFieldStyle(.roundedBorder)
            TextEditor(text: text(\.prompt))
                .font(.callout)
                .scrollContentBackground(.hidden)
                .padding(4)
                .frame(height: 130)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                .accessibilityLabel(tr("Auftrag für Claude Code", "Task for Claude Code"))
            HStack {
                Button(tr("Löschen", "Delete"), role: .destructive) {
                    state.editedIdea = nil
                    settings.ideas.removeAll { $0.id == idea.id }
                }
                Spacer()
                Button(tr("Fertig", "Done")) {
                    state.editedIdea = nil
                    if settings.ideas.contains(where: \.isEmpty) { settings.ideas.removeAll(where: \.isEmpty) }
                }
            }
            .controlSize(.small)
            Text(tr("Änderungen werden sofort gespeichert.", "Changes are saved right away."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var advice: Leftover.Advice? {
        store.snapshot.flatMap { Leftover.advice(for: $0, history: store.history, now: NetworkClock.now) }
    }

    private var leftover: String? {
        guard let snapshot = store.snapshot, let week = snapshot.windows.first(where: { $0.id == "seven_day" }),
              let reset = week.resetsAt, reset > NetworkClock.now else { return nil }
        let sessions = Leftover.fullSessions(weekPercent: week.percent, history: store.history)
        return tr("Diese Woche sind noch \(percentText(100 - week.percent)) übrig.", "\(percentText(100 - week.percent)) of this week’s limit is left.")
            + " " + Leftover.summary(resetsAt: reset, fullSessions: sessions, now: NetworkClock.now)
    }

    private func errorSection(_ error: UsageError) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if error == .notLoggedIn {
                if store.isLoggingIn {
                    Text(tr("Bitte im Browser bestätigen …", "Please confirm in your browser …")).font(.caption).foregroundStyle(.secondary)
                    Button(tr("Abbrechen", "Cancel")) { store.cancelLogin() }
                } else {
                    Button(tr("Mit Claude anmelden", "Sign in with Claude")) { store.login() }
                }
            } else if error == .cliMissing {
                Link(tr("Claude Code installieren", "Install Claude Code"), destination: URL(string: "https://code.claude.com/docs/en/setup")!)
            }
        }
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                if let date = store.snapshot?.fetchedAt {
                    let time = date.formatted(Date.FormatStyle(locale: appLocale).hour().minute())
                    Text(tr("Stand \(time)", "As of \(time)"))
                }
                Text(settings.intervalMinutes == 1 ? tr("Aktualisiert jede Minute", "Updates every minute")
                     : tr("Aktualisiert alle \(settings.intervalMinutes) Min.", "Updates every \(settings.intervalMinutes) min"))
            }
            .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(store.isLoading)
                .help(tr("Jetzt aktualisieren", "Refresh now"))
                .accessibilityLabel(tr("Jetzt aktualisieren", "Refresh now"))
            Button(tr("Beenden", "Quit")) { NSApp.terminate(nil) }
        }
    }
}

struct InstallButton: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Button(title) { updater.install() }.disabled(updater.isBusy)
    }

    private var title: String {
        switch updater.status {
        case .downloading: return tr("Wird geladen …", "Loading …")
        case .installing: return tr("Wird installiert …", "Installing …")
        default: return tr("Jetzt installieren", "Install now")
        }
    }
}

struct UpdateProblem: View {
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(reason).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            Link(tr("Von Hand laden", "Download manually"), destination: UpdateCheck.page)
        }
        .font(.caption)
    }
}

/// Änderungen aller Versionen, die neueste zuerst.
struct ChangelogView: View {
    @ObservedObject var updater: Updater
    @ObservedObject var state: ViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Änderungen", "Changes")).fontWeight(.medium)
                Spacer()
                Button(tr("Fertig", "Done")) { state.showsChangelog = false }.controlSize(.small)
            }
            if updater.releases.isEmpty {
                Text(updater.isBusy ? tr("Wird geladen …", "Loading …")
                    : tr("Die Liste ist noch nicht geladen. Suche dafür einmal nach Updates.", "The list hasn’t been loaded yet. Check for updates once to get it."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { ForEach(updater.releases) { release($0) } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 380)
            }
        }
        .onAppear { if updater.releases.isEmpty { updater.check() } }
    }

    private func release(_ release: Release) -> some View {
        let lines = release.notes(german: Language.isGerman).components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(tr("Version \(release.version)", "Version \(release.version)")).fontWeight(.semibold)
                if release.version == UpdateCheck.currentVersion {
                    Text(tr("installiert", "installed")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let date = release.date {
                    Text(date.formatted(Date.FormatStyle(locale: appLocale).day().month(.abbreviated).year())).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(lines.indices, id: \.self) { line(lines[$0]) }
        }
        .font(.callout)
    }

    @ViewBuilder
    private func line(_ text: String) -> some View {
        if text.hasPrefix("#") {
            Text(text.drop { $0 == "#" || $0 == " " }).font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
        } else if text.hasPrefix("- ") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                Text(formatted(String(text.dropFirst(2)))).fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
        } else {
            Text(formatted(text)).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func formatted(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

struct WindowRow: View {
    let window: UsageWindow
    let mode: ColorMode
    let forecast: Forecast?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(window.title)
                Spacer()
                // Warnung nie nur über die Farbe, sonst fehlt sie in den einfarbigen Modi.
                if window.percent >= 90 {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel(tr("Fast aufgebraucht", "Almost used up"))
                }
                Text(percentText(window.percent)).monospacedDigit().fontWeight(.medium)
            }
            .font(.callout)
            Meter(fraction: window.percent / 100, color: Color(nsColor: mode.base), showsGradient: mode == .traffic)
            // Zählt auch zwischen zwei Abfragen weiter.
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                ViewThatFits(in: .horizontal) {
                    resetRow(shortDay: false)
                    resetRow(shortDay: true)
                }
            }
            if let forecast { forecastLabel(forecast) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func forecastLabel(_ forecast: Forecast) -> some View {
        if forecast == .lastsUntilReset {
            Text(forecast.text).font(.caption).foregroundStyle(.secondary)
        } else {
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(forecast.lines().enumerated()), id: \.offset) { _, line in
                        Label(line, systemImage: "hourglass").lineLimit(1)
                    }
                }
            }
            .font(.caption).fontWeight(.medium)
        }
    }

    @ViewBuilder
    private func resetRow(shortDay: Bool) -> some View {
        if let text = resetText(shortDay: shortDay) {
            let rest = window.resetsAt.flatMap { remainingTime(until: $0) }.map { " · " + tr("noch \($0)", "\($0) left") } ?? ""
            Text(text + rest)
                .lineLimit(1)
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func resetText(shortDay: Bool) -> String? {
        guard let date = window.resetsAt else { return nil }
        if date <= NetworkClock.now { return tr("Wurde gerade zurückgesetzt", "Was just reset") }
        let time = relativeTime(date, shortDay: shortDay)
        return tr("Reset \(time)", "Resets \(time)")
    }
}

struct Meter: View {
    let fraction: Double
    let color: Color
    var showsGradient = false

    private var style: AnyShapeStyle {
        showsGradient
            ? AnyShapeStyle(LinearGradient(stops: UsageGradient.stops, startPoint: .leading, endPoint: .trailing))
            : AnyShapeStyle(color)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                // Der Verlauf gilt für die ganze Skala, sichtbar ist nur der verbrauchte Teil.
                Rectangle().fill(style).mask(alignment: .leading) {
                    Capsule().frame(width: geometry.size.width * min(max(fraction, 0), 1))
                }
            }
        }
        .frame(height: 6)
    }
}

struct StatisticsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var state: ViewState
    let color: Color
    let showsGradient: Bool

    private var range: Int { state.range }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // In manchen Sprachen passen die vier Namen nur kleiner nebeneinander.
            ViewThatFits(in: .horizontal) {
                pagePicker
                pagePicker.controlSize(.small)
                pagePicker.controlSize(.mini)
            }
            if state.page == .overview {
                sessionHistory
                Divider()
            } else if macs.count > 1 {
                macPicker
            }
            if let statistics = store.statistics.map({ data in shownMac.map(data.only) ?? data }) {
                switch state.page {
                case .overview: origin
                case .tokens:
                    if state.range == 0 { months } else { tokens(statistics) }
                case .projects: projects(statistics)
                case .times: times(statistics)
                }
            } else {
                Text(tr("Protokolle werden ausgewertet …", "Reading logs …")).font(.callout).foregroundStyle(.secondary)
            }
        }
        .onAppear { store.refreshStatistics() }
    }

    private var pagePicker: some View {
        Picker(tr("Statistik", "Statistics"), selection: $state.page) {
            ForEach(StatisticsPage.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    // MARK: Mehrere Macs

    /// Dieser Mac zuerst. Die Reihenfolge bestimmt die Farbe, daher gilt sie überall.
    private var macs: [String] { [CloudSync.ownName] + store.otherDevices.map(\.name) }

    /// Ein gewählter Mac kann inzwischen aus dem Abgleich verschwunden sein.
    private var shownMac: String? { state.mac.flatMap { macs.count > 1 && macs.contains($0) ? $0 : nil } }

    private var longTerm: LongTerm? { store.longTerm.map { data in shownMac.map(data.only) ?? data } }

    private func shade(_ mac: String) -> Color { color.opacity([1, 0.55, 0.3][min(macs.firstIndex(of: mac) ?? 0, 2)]) }

    private var macPicker: some View {
        Picker("Mac", selection: Binding(get: { shownMac }, set: { state.mac = $0 })) {
            Text(tr("Alle Macs", "All Macs")).tag(String?.none)
            ForEach(macs, id: \.self) { Text($0).tag(String?.some($0)) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }

    /// Macs, nach denen Balken aufgeteilt werden.
    private var stackedMacs: [String] { shownMac.map { [$0] } ?? macs }

    private struct StackPart: Identifiable {
        let mac: String
        let tokens: Int
        var id: String { mac }
    }

    private func stack(_ tokens: (String) -> Int) -> [StackPart] {
        stackedMacs.map { StackPart(mac: $0, tokens: tokens($0)) }.filter { $0.tokens > 0 }
    }

    /// Zerlegt eine Rangliste nach Macs.
    private func split(_ ranking: (String) -> [NamedTokens]) -> [String: [StackPart]] {
        guard stackedMacs.count > 1 else { return [:] }
        var result: [String: [StackPart]] = [:]
        for mac in stackedMacs {
            for item in ranking(mac) where item.tokens > 0 { result[item.name, default: []].append(.init(mac: mac, tokens: item.tokens)) }
        }
        return result
    }

    // MARK: Verlauf der Sitzung

    private var lineStyle: AnyShapeStyle {
        showsGradient
            ? AnyShapeStyle(LinearGradient(stops: UsageGradient.stops, startPoint: .bottom, endPoint: .top))
            : AnyShapeStyle(color)
    }

    @ViewBuilder
    private var sessionHistory: some View {
        let now = NetworkClock.now, hours = state.historyHours
        let isDaily = hours > 7 * 24
        let points = isDaily ? LinePoint.dailyPeaks(store.history, days: hours / 24, now: now)
            : LinePoint.make(store.history, hours: hours, now: now)
        let today = Calendar.current.startOfDay(for: now)
        let first = isDaily ? Calendar.current.date(byAdding: .day, value: 1 - hours / 24, to: today) ?? today
            : now.addingTimeInterval(-Double(hours) * 3600)
        let last = isDaily ? Calendar.current.date(byAdding: .day, value: 1, to: today) ?? now : now
        let selected = state.selectedTime.flatMap { time in
            isDaily ? points.first { $0.date == Calendar.current.startOfDay(for: time) }
                : points.min { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }
        }
        let rise = state.clickedTime.flatMap { isDaily ? Rise.day($0, in: store.history) : Rise.find(in: store.history, at: $0, hours: hours) }
        Picker(tr("Zeitraum", "Period"), selection: $state.historyHours) {
            ForEach(LinePoint.spans, id: \.self) { span in
                Text(span <= 24 ? tr("\(span) Std.", "\(span) h") : tr("\(span / 24) Tage", "\(span / 24) days")).tag(span)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        header(isDaily ? tr("Sitzung, höchster Stand pro Tag", "Session, daily peak") : tr("Sitzungsverlauf", "Session history"), detail: selected.map { point in
            let time = Date.FormatStyle(locale: appLocale).hour().minute()
            let format = isDaily ? Date.FormatStyle(locale: appLocale).weekday(.abbreviated).day().month(.abbreviated)
                : hours > 24 ? time.day().month(.abbreviated) : time
            return "\(point.date.formatted(format)): \(percentText(point.percent))"
        })
        if points.count < (isDaily ? 1 : 2) {
            Text(tr("Der Verlauf füllt sich ab jetzt mit jeder Aktualisierung.", "The history fills up from now on with every update."))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Chart {
                if let rise {
                    RectangleMark(xStart: .value(tr("Zeit", "Time"), max(rise.start, first)), xEnd: .value(tr("Zeit", "Time"), min(rise.end, last)))
                        .foregroundStyle(Color.primary.opacity(0.08))
                }
                ForEach(isDaily ? points : []) { point in
                    BarMark(x: .value(tr("Tag", "Day"), point.date, unit: .day), y: .value(tr("Prozent", "Percent"), point.percent), width: .fixed(6))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                        .foregroundStyle((showsGradient ? Color(nsColor: UsageGradient.color(point.percent)) : color)
                            .opacity(selected == nil || selected == point ? 1 : 0.4))
                }
                ForEach(isDaily ? [] : points) { point in
                    LineMark(x: .value(tr("Zeit", "Time"), point.date), y: .value(tr("Prozent", "Percent"), point.percent),
                             series: .value(tr("Abschnitt", "Segment"), point.segment))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(lineStyle)
                        .alignsMarkStylesWithPlotArea()
                }
                if !isDaily, let selected {
                    RuleMark(x: .value(tr("Zeit", "Time"), selected.date)).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value(tr("Zeit", "Time"), selected.date), y: .value(tr("Prozent", "Percent"), selected.percent))
                        .symbolSize(64)
                        .foregroundStyle(showsGradient ? Color(nsColor: UsageGradient.color(selected.percent)) : color)
                }
            }
            .chartXScale(domain: first...last)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel { Text(percentText(value.as(Int.self) ?? 0)) }
                }
            }
            .chartXAxis {
                if hours <= 24 {
                    AxisMarks(values: .stride(by: .hour, count: hours == 24 ? 6 : 2)) { _ in
                        AxisValueLabel(format: Date.FormatStyle(locale: appLocale).hour().minute())
                    }
                } else {
                    AxisMarks(values: .stride(by: .day, count: isDaily ? 7 : 1)) { _ in
                        AxisValueLabel(format: isDaily
                            ? Date.FormatStyle(locale: appLocale).day().month(.twoDigits)
                            : Date.FormatStyle(locale: appLocale).weekday(.abbreviated))
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    let left = proxy.plotFrame.map { geometry[$0].minX } ?? 0
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let place) = phase { state.selectedTime = proxy.value(atX: place.x - left) } else { state.selectedTime = nil }
                        }
                        .onTapGesture { place in
                            let time: Date? = proxy.value(atX: place.x - left)
                            // Ein zweiter Klick auf denselben Anstieg schließt die Erklärung wieder.
                            if let time, let rise, time >= rise.start, time <= rise.end { state.clickedTime = nil } else { state.clickedTime = time }
                        }
                }
            }
            .frame(height: 100)
            if state.clickedTime == nil {
                Text(isDaily ? tr("Klick auf einen Tag, um zu sehen, was so viel verbraucht hat.", "Click a day to see what used so much.")
                    : tr("Klick auf einen Anstieg, um zu sehen, was so viel verbraucht hat.", "Click a rise to see what used so much."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                causeOf(rise, isDaily: isDaily, showsDay: hours > 24)
            }
        }
    }

    // MARK: Ursache eines Anstiegs

    @ViewBuilder
    private func causeOf(_ rise: Rise?, isDaily: Bool, showsDay: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(tr("Was hat so viel verbraucht?", "What used so much?")).font(.callout).fontWeight(.medium)
            Spacer()
            Button { state.clickedTime = nil } label: { Image(systemName: "xmark").font(.caption) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(tr("Schließen", "Close"))
        }
        if let rise {
            Text(riseText(rise, isDaily: isDaily, showsDay: showsDay)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
            if let statistics = store.statistics {
                let cause = Cause(rise: rise, statistics: statistics, estimate: store.estimate, otherAccounts: store.otherAccounts)
                if cause.parts.isEmpty {
                    Text(tr("In dieser Zeit lief kein Claude Code. Der Verbrauch kam also von claude.ai oder einem anderen Gerät.",
                            "Claude Code wasn’t running during this time, so the usage came from claude.ai or another device."))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(cause.parts) { part in
                            if let conversation = part.conversation {
                                conversationRow(conversation, value: "≈ \(percentText(Double(part.percent)))")
                            } else {
                                plainRow(tr("Weitere (\(cause.restCount))", "Others (\(cause.restCount))"), part.percent)
                            }
                        }
                        if let external = cause.external, external > 0 { plainRow(tr("claude.ai und andere Geräte", "claude.ai and other devices"), external) }
                    }
                    Text(tr("Geschätzter Anteil an diesem Anstieg.", "Estimated share of this rise.")).font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(tr("Protokolle werden ausgewertet …", "Reading logs …")).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(tr("Hier ist das Limit nicht gestiegen.", "The limit didn’t rise here.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func riseText(_ rise: Rise, isDaily: Bool, showsDay: Bool) -> String {
        let day = Date.FormatStyle(locale: appLocale).weekday(.abbreviated).day().month(.abbreviated)
        let time = Date.FormatStyle(locale: appLocale).hour().minute()
        let growth = "+\(percentText(rise.percent))"
        if isDaily { return "\(rise.start.formatted(day)): \(growth)" }
        let isOneDay = Calendar.current.isDate(rise.start, inSameDayAs: rise.end)
        let start = showsDay ? "\(rise.start.formatted(day)), \(rise.start.formatted(time))" : rise.start.formatted(time)
        let end = showsDay && !isOneDay ? "\(rise.end.formatted(day)), \(rise.end.formatted(time))" : rise.end.formatted(time)
        return "\(start) – \(end): \(growth)"
    }

    private func plainRow(_ title: String, _ percent: Int) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text("≈ \(percentText(Double(percent)))").monospacedDigit()
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    /// Oben der Titel des Gesprächs, darunter Projekt, Modell und Mac.
    private func conversationRow(_ conversation: Conversation, value: String, showsDate: Bool = false) -> some View {
        var details = [conversation.models.prefix(2).joined(separator: ", ") + (conversation.models.count > 2 ? " …" : "")]
        if conversation.title != nil { details.insert(projectTitle(conversation.project), at: 0) }
        if macs.count > 1 { details.append(conversation.device) }
        if showsDate { details.append(conversation.last.formatted(Date.FormatStyle(locale: appLocale).day().month(.abbreviated))) }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.title ?? projectTitle(conversation.project)).lineLimit(1).truncationMode(.tail)
                Text(details.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Text(value).monospacedDigit().fixedSize()
        }
        .font(.caption)
        .help(conversation.title ?? projectTitle(conversation.project))
        .accessibilityElement(children: .combine)
    }

    // MARK: Tokens

    @ViewBuilder
    private func tokens(_ statistics: TokenStatistics) -> some View {
        let days = statistics.days(range)
        let models = statistics.models(range)
        let total = days.reduce(0) { $0 + $1.tokens }
        let byMac = Dictionary(stackedMacs.map { mac in
            (mac, Dictionary(statistics.only(mac).days(range).map { ($0.day, $0.tokens) }) { $1 })
        }) { $1 }
        let selected = state.selectedDay.flatMap { date in
            days.first { $0.day == Calendar.current.startOfDay(for: date) }
        }
        rangePicker
        HStack(alignment: .top) {
            tile(tr("Heute", "Today"), compact(days.last?.tokens ?? 0))
            tile(tr("\(range) Tage", "\(range) days"), compact(total))
            tile(tr("Ø pro Tag", "Avg. per day"), compact(total / range))
        }
        header(tr("Tokens pro Tag", "Tokens per day"), detail: selected.map {
            "\($0.day.formatted(Date.FormatStyle(locale: appLocale).weekday(.abbreviated).day().month(.abbreviated))): \(compact($0.tokens))"
        })
        Chart(days) { day in
            let parts = stack { byMac[$0]?[day.day] ?? 0 }
            ForEach(parts) { part in
                BarMark(x: .value(tr("Tag", "Day"), day.day, unit: .day), y: .value("Tokens", part.tokens),
                        width: .fixed(range == 7 ? 22 : range == 14 ? 13 : 6))
                    .clipShape(barShape(isTop: part.mac == parts.last?.mac))
                    .foregroundStyle(shade(part.mac).opacity(selected == nil || selected == day ? 1 : 0.4))
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                AxisValueLabel { Text(compact(value.as(Int.self) ?? 0)) }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : range == 14 ? 3 : 7)) { _ in
                AxisValueLabel(format: range == 7
                    ? Date.FormatStyle(locale: appLocale).weekday(.abbreviated)
                    : Date.FormatStyle(locale: appLocale).day().month(.twoDigits), centered: range == 7)
            }
        }
        .chartXSelection(value: $state.selectedDay)
        .frame(height: 110)

        breakdown(models: models, split: split { statistics.only($0).models(range) }, devices: statistics.devices(range), value: statistics.cost(range),
                  period: tr("\(range) Tage", "\(range) days"))
    }

    @ViewBuilder
    private func breakdown(models: [NamedTokens], split: [String: [StackPart]], devices: [NamedTokens], value: Double, period: String) -> some View {
        if !models.isEmpty {
            header(tr("Nach Modell", "By model"), detail: nil)
            ranking(models, split, limit: 5, nameWidth: 84)
        }
        if stackedMacs.count > 1 {
            header(tr("Nach Mac", "By Mac"), detail: nil)
            // Zugleich die Legende für die geteilten Balken.
            ranking(devices, Dictionary(devices.map { ($0.name, [StackPart(mac: $0.name, tokens: $0.tokens)]) }) { $1 }, limit: 5, nameWidth: 120)
        }
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(tr("Gegenwert, \(period)", "API value, \(period)")).fontWeight(.medium)
                Spacer()
                Text("≈ \(dollars(value))").fontWeight(.semibold).monospacedDigit()
            }
            .font(.callout)
            Text(tr("So viel hätte dieselbe Nutzung über die API etwa gekostet, Cache eingerechnet.",
                    "Roughly what the same usage would have cost through the API, including cache."))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        tokenNote
    }

    // MARK: Monate

    @ViewBuilder
    private var months: some View {
        if let longTerm {
            let months = longTerm.months()
            let current = months[months.count - 1]
            let selected = months.first { $0.shortName == state.selectedMonth }
            let byMac = Dictionary(stackedMacs.map { mac in
                (mac, Dictionary(longTerm.only(mac).months().map { ($0.month, $0.tokens) }) { $1 })
            }) { $1 }
            rangePicker
            HStack(alignment: .top) {
                tile(current.name, compact(current.tokens))
                tile(tr("Vormonat", "Last month"), months.count > 1 ? compact(months[months.count - 2].tokens) : "–")
                tile(tr("12 Monate", "12 months"), compact(months.reduce(0) { $0 + $1.tokens }))
            }
            header(tr("Tokens pro Monat", "Tokens per month"), detail: selected.map {
                "\($0.name): \(compact($0.tokens)), ≈ \(dollars($0.cost))"
            })
            Chart(months) { month in
                let parts = stack { byMac[$0]?[month.month] ?? 0 }
                // Auch leere Monate brauchen ihren Platz auf der Achse.
                ForEach(parts.isEmpty ? [StackPart(mac: macs[0], tokens: 0)] : parts) { part in
                    BarMark(x: .value(tr("Monat", "Month"), month.shortName), y: .value("Tokens", part.tokens),
                            width: .fixed(months.count > 7 ? 14 : 22))
                        .clipShape(barShape(isTop: part.mac == parts.last?.mac))
                        .foregroundStyle(shade(part.mac).opacity(selected == nil || selected == month ? 1 : 0.4))
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel { Text(compact(value.as(Int.self) ?? 0)) }
                }
            }
            .chartXAxis { AxisMarks { _ in AxisValueLabel() } }
            .chartXSelection(value: $state.selectedMonth)
            .frame(height: 110)
            if let comparison = longTerm.comparison() {
                Text(comparison).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let note = longTerm.coverageNote() {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            breakdown(models: longTerm.ranking(by: \.model), split: split { longTerm.only($0).ranking(by: \.model) }, devices: longTerm.ranking(by: \.device),
                      value: current.cost, period: current.name)
        }
    }

    private var rangePicker: some View {
        Picker(tr("Zeitraum", "Period"), selection: $state.range) {
            Text(tr("7 Tage", "7 days")).tag(7)
            Text(tr("14 Tage", "14 days")).tag(14)
            Text(tr("30 Tage", "30 days")).tag(30)
            Text(tr("Monate", "Months")).tag(0)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func barShape(isTop: Bool) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: isTop ? 3 : 0, topTrailingRadius: isTop ? 3 : 0)
    }

    private var tokenNote: some View {
        let count = macs.count
        return Text(shownMac.map { tr("Nur Claude Code auf „\($0)“, ohne Cache-Lesezugriffe.", "Claude Code on “\($0)” only, tokens without cache reads.") } ?? (count == 1
            ? tr("Nur Claude Code auf diesem Mac, ohne Cache-Lesezugriffe.", "Claude Code on this Mac only, tokens without cache reads.")
            : tr("Nur Claude Code auf deinen \(count) Macs, ohne Cache-Lesezugriffe.", "Claude Code on your \(count) Macs only, tokens without cache reads.")))
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func ranking(_ items: [NamedTokens], _ split: [String: [StackPart]] = [:], limit: Int, nameWidth: CGFloat) -> some View {
        VStack(spacing: 7) {
            ForEach(items.prefix(limit)) { rankingRow($0, split[$0.name] ?? [], max: items[0].tokens, nameWidth: nameWidth) }
            if items.count > limit {
                let rest = items.dropFirst(limit).reduce(0) { $0 + $1.tokens }
                rankingRow(NamedTokens(name: tr("Weitere (\(items.count - limit))", "Others (\(items.count - limit))"), tokens: rest),
                           max: items[0].tokens, nameWidth: nameWidth)
            }
        }
    }

    // MARK: Projekte

    @ViewBuilder
    private func projects(_ statistics: TokenStatistics) -> some View {
        let projects = range == 0 ? longTerm?.ranking(by: \.project) ?? [] : statistics.projects(range)
        let parts = split { mac in range == 0 ? longTerm?.only(mac).ranking(by: \.project) ?? [] : statistics.only(mac).projects(range) }
        rangePicker
        header(tr("Tokens pro Projekt", "Tokens per project"), detail: range == 0 ? tr("12 Monate", "12 months") : nil)
        if projects.isEmpty {
            Text(tr("In diesem Zeitraum gab es keine Nutzung.", "No usage in this period.")).font(.caption).foregroundStyle(.secondary)
        } else {
            ranking(projects.map { NamedTokens(name: projectTitle($0.name), tokens: $0.tokens) },
                    Dictionary(parts.map { (projectTitle($0.key), $0.value) }) { $0 + $1 }, limit: 8, nameWidth: 120)
            if stackedMacs.count > 1 {
                HStack(spacing: 12) { ForEach(stackedMacs, id: \.self) { legend(shade($0), $0).lineLimit(1) } }
            }
        }
        tokenNote
        conversations(statistics)
    }

    // MARK: Teuerste Gespräche

    @ViewBuilder
    private func conversations(_ statistics: TokenStatistics) -> some View {
        // Einzelne Gespräche sind nur für die letzten 30 Tage bekannt.
        let count = range == 0 ? 30 : range
        let top = statistics.topConversations(count)
        let outdated = store.otherDevices.map(\.name).filter { mac in
            shownMac ?? mac == mac && statistics.entries.contains { $0.device == mac && $0.session == nil }
        }
        if !top.isEmpty || !outdated.isEmpty {
            Divider()
            header(tr("Teuerste Gespräche", "Most expensive conversations"), detail: tr("\(count) Tage", "\(count) days"))
            if !top.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(top.prefix(5)) { conversationRow($0, value: "≈ \(dollars($0.cost))", showsDate: true) }
                }
                Text(tr("Gegenwert nach API-Preisen. Je höher, desto mehr vom Limit ging drauf.", "Value at API prices. The higher it is, the more of your limit was used."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let mac = outdated.first {
                Text(tr("Gespräche von „\(mac)“ erscheinen, sobald dort Version 1.10 läuft.", "Conversations from “\(mac)” appear once it runs version 1.10."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Aktivität nach Wochentag und Uhrzeit

    private static var weekdays: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = appLocale
        let fromSunday = calendar.shortStandaloneWeekdaySymbols
        return Array(fromSunday[1...] + fromSunday[..<1])
    }

    private static func hours(_ start: Int, _ end: Int) -> String { tr("\(start)–\(end) Uhr", "\(start):00–\(end):00") }

    @ViewBuilder
    private func times(_ statistics: TokenStatistics) -> some View {
        let grid = statistics.heatmap()
        let highest = grid.joined().max() ?? 0
        let dayWidth: CGFloat = Language.isGerman || Language.active == .japanese ? 20 : 32
        header(tr("Wann nutzt du Claude Code?", "When do you use Claude Code?"), detail: state.hoveredCell.map {
            "\(Self.weekdays[$0[0]]) \(Self.hours($0[1], $0[1] + 1)): \(compact(grid[$0[0]][$0[1]]))"
        })
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 2) {
                    Text(Self.weekdays[day]).font(.caption).foregroundStyle(.secondary)
                        .frame(width: dayWidth, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(cellColor(grid[day][hour], highest))
                            .frame(height: 16)
                            .onHover { inside in
                                if inside { state.hoveredCell = [day, hour] }
                                else if state.hoveredCell == [day, hour] { state.hoveredCell = nil }
                            }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Self.weekdays[day]): \(compact(grid[day].reduce(0, +))) Tokens")
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: dayWidth + 2, height: 1)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(tr("\(hour) Uhr", "\(hour):00")).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        HStack(spacing: 3) {
            Text(tr("Wenig", "Less"))
            ForEach(0..<5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2).fill(levelColor(level)).frame(width: 12, height: 12)
            }
            Text(tr("Viel", "More"))
            Spacer()
            Text(tr("Letzte 30 Tage", "Last 30 days"))
        }
        .font(.caption).foregroundStyle(.secondary)
        tokenNote
    }

    /// Fünf Stufen wie bei GitHub. Die Wurzel sorgt dafür, dass ein einzelner Spitzenwert nicht alles andere verblassen lässt.
    private func cellColor(_ value: Int, _ highest: Int) -> Color {
        guard value > 0, highest > 0 else { return levelColor(0) }
        return levelColor(min(Int((Double(value) / Double(highest)).squareRoot() * 4) + 1, 4))
    }

    private func levelColor(_ level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.07) : color.opacity([0.3, 0.5, 0.75, 1][level - 1])
    }

    // MARK: Schätzung außerhalb von Claude Code

    @ViewBuilder
    private var origin: some View {
        header(tr("Woher kommt der Verbrauch?", "Where does usage come from?"), detail: tr("Schätzung", "Estimate"))
        if let estimate = store.estimate {
            let today = Calendar.current.startOfDay(for: NetworkClock.now)
            let start = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
            let rows = [(tr("Heute", "Today"), estimate.share(from: today)), (tr("7 Tage", "7 days"), estimate.share(from: start))]
            if rows.contains(where: { $0.1 != nil }) {
                if store.otherDevices.isEmpty {
                    ForEach(rows, id: \.0) { originRow($0.0, $0.1) }
                    HStack(spacing: 12) {
                        legend(color, tr("Claude Code hier", "Claude Code here"))
                        legend(Self.externalColor, tr("claude.ai und andere Geräte", "claude.ai and other devices"))
                    }
                } else {
                    originByMac(rows)
                }
                if let since = estimate.since, since > start {
                    let day = since.formatted(Date.FormatStyle(locale: appLocale).day().month(.wide))
                    Text(tr("Daten seit \(day)", "Data since \(day)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                let done = min(estimate.segments, UsageEstimate.neededSegments), needed = UsageEstimate.neededSegments
                Text(tr("Sammelt noch Daten (\(done) von \(needed) Messabschnitten). Dafür muss dein Limit noch etwas steigen.",
                        "Still collecting data (\(done) of \(needed) samples). Your limit needs to rise a bit more for this."))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Mehrere Macs: Balken mit einem Abschnitt je Mac, darunter eine Tabelle, die zugleich Legende ist.
    @ViewBuilder
    private func originByMac(_ rows: [(String, UsageEstimate.Share?)]) -> some View {
        let macs = [CloudSync.ownName] + store.otherDevices.filter { !store.otherAccounts.contains($0.id) }.map(\.name)
        ForEach(rows, id: \.0) { title, share in
            HStack(spacing: 8) {
                Text(title).lineLimit(1).fixedSize().frame(width: 64, alignment: .leading)
                if let share {
                    GeometryReader { geometry in
                        HStack(spacing: 0) {
                            ForEach(macs.indices, id: \.self) { index in
                                let width = geometry.size.width * (share.part(macs[index])?.fraction ?? 0)
                                Rectangle().fill(shade(macs[index])).frame(width: max(width - 2, 0)).padding(.trailing, min(width, 2))
                            }
                            Rectangle().fill(Self.externalColor)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    .frame(height: 8)
                } else {
                    Text(tr("noch zu wenig Daten", "not enough data yet")).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .font(.caption)
            .accessibilityHidden(true)
        }
        let percents = rows.map { $0.1?.percents(macs) }
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 5) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(rows, id: \.0) { Text($0.0).foregroundStyle(.secondary) }
            }
            ForEach(macs.indices, id: \.self) { index in
                originTableRow(shade(macs[index]), macs[index], percents.map { $0?[index] })
            }
            originTableRow(Self.externalColor, tr("claude.ai und andere Geräte", "claude.ai and other devices"), percents.map { $0?.last })
        }
        .font(.caption)
    }

    private func originTableRow(_ color: Color, _ title: String, _ values: [Int?]) -> some View {
        GridRow {
            legend(color, title).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
            ForEach(values.indices, id: \.self) { index in
                Text(values[index].map { "≈ \(percentText(Double($0)))" } ?? "–").monospacedDigit().fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private static let externalColor = Color(nsColor: .systemGray)

    private func originRow(_ title: String, _ share: UsageEstimate.Share?) -> some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).fixedSize().frame(width: 64, alignment: .leading)
            if let share {
                let external = share.externalPercent
                Text("≈ \(percentText(100 - external))").monospacedDigit().frame(width: 48, alignment: .leading)
                GeometryReader { geometry in
                    let gap: CGFloat = external == 0 || external == 100 ? 0 : 2
                    HStack(spacing: gap) {
                        Rectangle().fill(color)
                            .frame(width: (geometry.size.width - gap) * CGFloat(100 - external) / 100)
                        Rectangle().fill(Self.externalColor)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                .frame(height: 8)
                Text("≈ \(percentText(external))").monospacedDigit().frame(width: 48, alignment: .trailing)
            } else {
                Text(tr("noch zu wenig Daten", "not enough data yet")).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(share.map {
            tr("\(title), geschätzt \(100 - $0.externalPercent) Prozent Claude Code hier, \($0.externalPercent) Prozent claude.ai und andere Geräte",
               "\(title), estimated \(100 - $0.externalPercent) percent Claude Code here, \($0.externalPercent) percent claude.ai and other devices")
        } ?? tr("\(title), noch zu wenig Daten", "\(title), not enough data yet"))
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rankingRow(_ model: NamedTokens, _ parts: [StackPart] = [], max: Int, nameWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(model.name).lineLimit(1).truncationMode(.middle).frame(width: nameWidth, alignment: .leading)
            if parts.isEmpty {
                Meter(fraction: Double(model.tokens) / Double(Swift.max(max, 1)), color: color)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ForEach(parts) { part in
                            Rectangle().fill(shade(part.mac))
                                .frame(width: geometry.size.width * Double(part.tokens) / Double(Swift.max(max, 1)))
                        }
                    }
                    .clipShape(Capsule())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Capsule().fill(Color.primary.opacity(0.12)))
                }
                .frame(height: 6)
            }
            Text(compact(model.tokens)).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func header(_ title: String, detail: String?) -> some View {
        HStack {
            Text(title).font(.callout).fontWeight(.medium)
            Spacer()
            Text(detail ?? " ").font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: Settings
    @ObservedObject var notifier: Notifier
    @ObservedObject var updater: Updater
    @ObservedObject var state: ViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            segmented(tr("Bereich", "Section"), $state.settingsPage, SettingsPage.allCases, \.title)
            switch state.settingsPage {
            case .display: display
            case .notifications: notifications
            case .general: general
            }
        }
        .font(.callout)
    }

    // MARK: Anzeige

    @ViewBuilder
    private var display: some View {
        section(tr("Symbol", "Icon")) {
            HStack(spacing: 4) {
                ForEach(MenuSymbol.allCases) { symbol in
                    choice(symbol.title, selected: settings.symbol == symbol) {
                        settings.symbol = symbol
                    } label: {
                        Image(nsImage: symbol.image(percent: 65, tint: nil)).frame(width: 26, height: 22)
                    }
                }
            }
        }
        section(tr("In der Menüleiste zeigen", "Show in the menu bar")) {
            segmented(tr("In der Menüleiste zeigen", "Show in the menu bar"), $settings.menuContent, MenuContent.allCases, \.title)
            segmented(tr("Welches Limit", "Which limit"), $settings.menuSource, MenuSource.allCases, \.title)
            check(tr("Zeit bis zum Reset anzeigen", "Show time until reset"), $settings.showCountdown)
        }
        section(tr("Farbe", "Color")) {
            HStack(spacing: 6) {
                ForEach(ColorMode.allCases) { mode in
                    choice(mode.title, selected: settings.colorMode == mode) {
                        settings.colorMode = mode
                    } label: {
                        swatch(mode).frame(width: 28, height: 24)
                    }
                }
            }
            Text(settings.colorMode.title).font(.caption).foregroundStyle(.secondary)
            check(tr("Prozentzahl nach Verbrauch einfärben", "Color the percentage by usage"), $settings.tintPercent)
            check(tr("Symbol in der Menüleiste einfärben", "Color the menu bar icon"), $settings.tintSymbol)
        }
        section(tr("Darstellung", "Appearance")) {
            segmented(tr("Darstellung", "Appearance"), $settings.appearance, Appearance.allCases, \.title)
        }
        section(tr("Sprache", "Language")) {
            Picker(tr("Sprache", "Language"), selection: $settings.language) {
                ForEach(Language.choices) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    // MARK: Mitteilungen

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                check(tr("Warnen, wenn ein Limit erreicht", "Warn when a limit reaches"), $settings.warnEnabled)
                HStack(spacing: 4) {
                    ForEach(Settings.thresholdChoices, id: \.self) { value in
                        choice(tr("Warnung bei \(percentText(value))", "Warning at \(percentText(value))"),
                               selected: settings.thresholds.contains(value)) {
                            settings.thresholds.formSymmetricDifference([value])
                        } label: {
                            Text(percentText(value)).font(.caption).monospacedDigit().frame(width: 40, height: 20)
                        }
                    }
                }
                .padding(.leading, 20)
                .disabled(!settings.warnEnabled)
                .opacity(settings.warnEnabled ? 1 : 0.4)
            }
            explained(tr("Warnen, wenn das Tempo zu hoch ist", "Warn when the pace is too high"), $settings.warnForecast,
                      tr("Meldet sich, sobald ein Limit voraussichtlich vor dem Reset voll ist.",
                         "Lets you know as soon as a limit is likely to fill up before its reset."))
            explained(tr("Melden, wenn wieder frei", "Tell me when it’s available again"), $settings.announceReset,
                      tr("Nur nach einer Warnung beim Erreichen eines Limits.", "Only after a warning about reaching a limit."))
            VStack(alignment: .leading, spacing: 6) {
                explained(tr("An übriges Wochenlimit erinnern", "Remind me of unused weekly limit"), $settings.remindWeek,
                          tr("Zwei Tage vor dem Reset, wenn noch mindestens \(percentText(Leftover.week.minimum)) übrig sind.",
                             "Two days before the reset, if at least \(percentText(Leftover.week.minimum)) is left."))
                explained(tr("Auch vor jedem Sitzungs-Reset", "Before every session reset, too"), $settings.remindSession,
                          tr("Eine Stunde vorher, wenn noch mindestens \(percentText(Leftover.session.minimum)) übrig sind.",
                             "One hour before, if at least \(percentText(Leftover.session.minimum)) is left."))
            }
            explained(tr("Wochenrückblick", "Weekly review"), $settings.weeklyReview,
                      tr("Sonntags um 18 Uhr: Tokens, Top-Projekt und aktivster Tag.",
                         "Sundays at 6 PM: tokens, top project and busiest day."))
            Button(tr("Mitteilung testen", "Test notification")) { notifier.sendTest() }.controlSize(.small)
            if let problem = notifier.problem {
                VStack(alignment: .leading, spacing: 4) {
                    Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Link(tr("Systemeinstellungen öffnen", "Open System Settings"),
                         destination: Notifier.systemSettings)
                }
                .font(.caption)
            } else if notifier.vanishesQuickly {
                VStack(alignment: .leading, spacing: 4) {
                    note(tr("macOS blendet Mitteilungen nach 5 Sekunden aus. Damit sie stehen bleiben, wähle dort den Hinweisstil „Dauerhaft“.",
                            "macOS hides notifications after 5 seconds. To keep them on screen, choose the “Persistent” alert style there."))
                    Link(tr("Systemeinstellungen öffnen", "Open System Settings"), destination: Notifier.systemSettings).font(.caption)
                }
            }
        }
        .onAppear { notifier.refreshStatus() }
    }

    // MARK: Allgemein

    private var general: some View {
        VStack(alignment: .leading, spacing: 14) {
            section(tr("Aktualisieren alle … Minuten", "Update every … minutes")) {
                segmented(tr("Intervall", "Interval"), $settings.intervalMinutes, Settings.intervals, \.description)
            }
            section(tr("Fenster öffnen mit", "Open the window with")) {
                segmented(tr("Tastenkürzel", "Keyboard shortcut"), $settings.shortcut, Shortcut.allCases, \.title)
                if state.shortcutFailed {
                    note(tr("macOS hat dieses Tastenkürzel abgelehnt.", "macOS rejected this shortcut."), isError: true)
                } else if settings.shortcut == .optionCommandC {
                    note(tr("Im Finder kopiert ⌥⌘C sonst den Dateipfad. Das geht nicht, solange dieses Kürzel aktiv ist.",
                            "In Finder, ⌥⌘C normally copies the file path. That won’t work while this shortcut is active."))
                }
            }
            section(tr("Mehrere Macs", "Multiple Macs")) {
                check(tr("Statistik mit anderen Macs teilen", "Share statistics with other Macs"), $settings.syncEnabled)
                if settings.syncEnabled {
                    note(tr("Über: \(CloudSync.displayName(settings.syncFolder))", "Via: \(CloudSync.displayName(settings.syncFolder))"))
                    HStack {
                        Button(tr("Ordner wählen …", "Choose folder …")) { state.chooseSyncFolder() }
                        if !settings.syncFolder.isEmpty {
                            Button(tr("iCloud Drive nutzen", "Use iCloud Drive")) { settings.syncFolder = "" }
                        }
                    }
                    .controlSize(.small)
                }
                if settings.syncEnabled, !store.otherAccounts.isEmpty {
                    note(tr("Ein Mac nutzt ein anderes Claude-Konto. Sein Verlauf der Limits wird nicht übernommen.",
                            "One Mac uses a different Claude account. Its limit history isn’t included."))
                }
                if let problem = store.syncError {
                    note(problem, isError: true)
                } else if settings.syncEnabled {
                    note(syncStatus)
                }
            }
            section(tr("Statistik exportieren", "Export statistics")) {
                Button(tr("Als CSV sichern …", "Save as CSV …")) { state.exportCSV() }
                    .controlSize(.small)
                    .disabled(store.longTerm == nil)
                note(tr("Eine Zeile pro Tag, Projekt und Modell, für Numbers oder Excel.",
                        "One row per day, project and model, for Numbers or Excel."))
            }
            VStack(alignment: .leading, spacing: 6) {
                check(tr("Beim Anmelden am Mac starten", "Start when I log in to my Mac"), Binding(
                    get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
                if let message = store.launchAtLoginError { note(message, isError: true) }
                check(tr("Internetzeit statt Mac-Uhr verwenden", "Use internet time, not the Mac clock"), $settings.networkTime)
                if settings.networkTime { note(clockStatus) }
                check(tr("Einmal am Tag nach Updates suchen", "Check for updates once a day"), $settings.checkUpdates)
                if settings.checkUpdates {
                    check(tr("Updates automatisch installieren", "Install updates automatically"), $settings.autoInstall)
                }
                note(updateStatus)
                HStack {
                    if updater.available != nil {
                        InstallButton(updater: updater)
                    } else {
                        Button(tr("Jetzt suchen", "Check now")) { updater.check() }.disabled(updater.isBusy)
                    }
                    Button(tr("Was ist neu?", "What’s new?")) { state.showsChangelog = true }
                }
                .controlSize(.small)
                if case .installFailed(let reason) = updater.status { UpdateProblem(reason: reason) }
            }
        }
        .onAppear { store.refreshStatistics() }
    }

    private var clockStatus: String {
        guard let deviation = store.macDeviation else {
            return tr("Noch nicht abgerufen, bis dahin gilt die Mac-Uhr.", "Not available yet, using the Mac clock until then.")
        }
        guard abs(deviation) >= 1 else { return tr("Die Mac-Uhr geht richtig.", "The Mac clock is accurate.") }
        let time = Duration.seconds(abs(deviation)).formatted(
            .units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2).locale(appLocale))
        return deviation > 0 ? tr("Die Mac-Uhr geht vor: \(time)", "The Mac clock is fast by \(time)")
            : tr("Die Mac-Uhr geht nach: \(time)", "The Mac clock is slow by \(time)")
    }

    private var updateStatus: String {
        let version = tr("Version \(UpdateCheck.currentVersion)", "Version \(UpdateCheck.currentVersion)")
        if let new = updater.available { return tr("\(version), neu: \(new)", "\(version), new: \(new)") }
        switch updater.status {
        case .unknown, .downloading, .installing, .installFailed: return version
        case .checking: return tr("\(version), suche …", "\(version), checking …")
        case .upToDate: return tr("\(version) ist aktuell", "\(version) is up to date")
        case .failed: return tr("\(version), GitHub nicht erreichbar", "\(version), could not reach GitHub")
        }
    }

    private func check(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).toggleStyle(.checkbox)
    }

    private func explained(_ title: String, _ value: Binding<Bool>, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            check(title, value)
            note(text).padding(.leading, 20)
        }
    }

    private func note(_ text: String, isError: Bool = false) -> some View {
        Text(text).font(.caption).foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var syncStatus: String {
        guard !store.otherDevices.isEmpty else {
            return tr("Noch kein anderer Mac gefunden. Schalte die Option auch dort ein.", "No other Mac found yet. Turn this option on there, too.")
        }
        return store.otherDevices.map { tr("\($0.name): Stand \(relativeTime($0.updated))", "\($0.name): updated \(relativeTime($0.updated))") }.joined(separator: "\n")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.medium)
            content()
        }
    }

    private func segmented<Value: Hashable>(
        _ label: String, _ selection: Binding<Value>, _ values: [Value], _ title: KeyPath<Value, String>
    ) -> some View {
        Picker(label, selection: selection) {
            ForEach(values, id: \.self) { Text($0[keyPath: title]).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func choice<Label: View>(
        _ title: String, selected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(selected ? 0.14 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(selected ? 0.5 : 0)))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func swatch(_ mode: ColorMode) -> some View {
        if mode == .traffic {
            Circle()
                .fill(LinearGradient(stops: UsageGradient.stops, startPoint: .leading, endPoint: .trailing))
                .frame(width: 16, height: 16)
        } else {
            Circle().fill(Color(nsColor: mode.base)).frame(width: 16, height: 16)
        }
    }
}
