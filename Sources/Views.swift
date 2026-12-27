//claude
import AppKit
import Charts
import SwiftUI

func compact(_ value: Int) -> String {
    value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(german))
}

enum Tab: String, CaseIterable, Identifiable {
    case limits, statistics, settings
    var id: String { rawValue }
    var title: String { ["limits": "Limits", "statistics": "Statistik", "settings": "Optionen"][rawValue]! }
}

enum StatisticsPage: String, CaseIterable, Identifiable {
    case overview, tokens, projects, times
    var id: String { rawValue }
    var title: String {
        ["overview": "Verlauf", "tokens": "Tokens", "projects": "Projekte", "times": "Zeiten"][rawValue]!
    }
}

/// Zustand der Oberfläche. @State ist ein Makro, das den reinen Command Line Tools fehlt.
@MainActor
final class ViewState: ObservableObject {
    @Published var tab: Tab
    @Published var page: StatisticsPage = .overview
    @Published var range = 7
    @Published var hoveredCell: [Int]?
    @Published var selectedDay: Date?
    @Published var selectedTime: Date?

    init(tab: Tab = .limits) { self.tab = tab }
}

struct UsageView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: Settings
    @ObservedObject var notifier: Notifier
    @ObservedObject var state: ViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Claude-Nutzung").font(.headline)
                Spacer()
                if let plan = store.snapshot?.plan {
                    Text(plan.capitalized).font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Ansicht", selection: $state.tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch state.tab {
            case .limits: limits
            case .statistics: StatisticsView(store: store, state: state, color: Color(nsColor: settings.colorMode.base),
                                              showsGradient: settings.colorMode == .traffic)
            case .settings: SettingsView(store: store, settings: settings, notifier: notifier)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 340)
    }

    @ViewBuilder
    private var limits: some View {
        if let snapshot = store.snapshot {
            ForEach(snapshot.windows) { window in
                WindowRow(window: window, mode: settings.colorMode,
                          forecast: Forecast.make(for: window, history: store.history, now: snapshot.fetchedAt))
            }
        } else if store.error == nil {
            Text("Wird geladen …").foregroundStyle(.secondary)
        }
        if let error = store.error { errorSection(error) }
    }

    private func errorSection(_ error: UsageError) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            if error == .notLoggedIn {
                if store.isLoggingIn {
                    Text("Bitte im Browser bestätigen …").font(.caption).foregroundStyle(.secondary)
                    Button("Abbrechen") { store.cancelLogin() }
                } else {
                    Button("Mit Claude anmelden") { store.login() }
                }
            } else if error == .cliMissing {
                Link("Claude Code installieren", destination: URL(string: "https://code.claude.com/docs/en/setup")!)
            }
        }
    }

    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                if let date = store.snapshot?.fetchedAt {
                    Text("Stand \(date.formatted(Date.FormatStyle(locale: german).hour().minute()))")
                }
                Text("Aktualisiert alle \(settings.intervalMinutes) Min.")
            }
            .font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .disabled(store.isLoading)
                .help("Jetzt aktualisieren")
                .accessibilityLabel("Jetzt aktualisieren")
            Button("Beenden") { NSApp.terminate(nil) }
        }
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
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Fast aufgebraucht")
                }
                Text("\(Int(window.percent.rounded())) %").monospacedDigit().fontWeight(.medium)
            }
            .font(.callout)
            Meter(fraction: window.percent / 100, color: Color(nsColor: mode.base), showsGradient: mode == .traffic)
            if let text = resetText { Text(text).font(.caption).foregroundStyle(.secondary) }
            if let forecast { forecastLabel(forecast) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func forecastLabel(_ forecast: Forecast) -> some View {
        if forecast == .lastsUntilReset {
            Text(forecast.text).font(.caption).foregroundStyle(.secondary)
        } else {
            Label(forecast.text, systemImage: "hourglass").font(.caption).fontWeight(.medium)
        }
    }

    private var resetText: String? {
        guard let date = window.resetsAt else { return nil }
        if date <= Date() { return "Wurde gerade zurückgesetzt" }
        return "Reset \(relativeTime(date))"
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
            Picker("Statistik", selection: $state.page) {
                ForEach(StatisticsPage.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if state.page == .overview {
                sessionHistory
                Divider()
            }
            if let statistics = store.statistics {
                switch state.page {
                case .overview: origin
                case .tokens: tokens(statistics)
                case .projects: projects(statistics)
                case .times: times(statistics)
                }
            } else {
                Text("Protokolle werden ausgewertet …").font(.callout).foregroundStyle(.secondary)
            }
        }
        .onAppear { store.refreshStatistics() }
    }

    // MARK: Verlauf der Sitzung

    private struct LinePoint: Identifiable {
        let date: Date
        let percent: Double
        let segment: Int
        var id: Date { date }
    }

    /// Lücken über 45 Minuten (Mac aus) werden nicht mit einer Linie überbrückt.
    private var linePoints: [LinePoint] {
        let start = Date().addingTimeInterval(-86_400)
        var segment = 0
        var previous: Date?
        return store.history.filter { $0.date > start }.map { point in
            if let previous, point.date.timeIntervalSince(previous) > 45 * 60 { segment += 1 }
            previous = point.date
            return LinePoint(date: point.date, percent: point.session, segment: segment)
        }
    }

    private var lineStyle: AnyShapeStyle {
        showsGradient
            ? AnyShapeStyle(LinearGradient(stops: UsageGradient.stops, startPoint: .bottom, endPoint: .top))
            : AnyShapeStyle(color)
    }

    @ViewBuilder
    private var sessionHistory: some View {
        let points = linePoints
        let selected = state.selectedTime.flatMap { time in
            points.min { abs($0.date.timeIntervalSince(time)) < abs($1.date.timeIntervalSince(time)) }
        }
        header("Sitzung, letzte 24 Stunden", detail: selected.map {
            "\($0.date.formatted(Date.FormatStyle(locale: german).hour().minute())): \(Int($0.percent.rounded())) %"
        })
        if points.count < 2 {
            Text("Der Verlauf füllt sich ab jetzt mit jeder Aktualisierung.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Zeit", point.date), y: .value("Prozent", point.percent),
                             series: .value("Abschnitt", point.segment))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(lineStyle)
                        .alignsMarkStylesWithPlotArea()
                }
                if let selected {
                    RuleMark(x: .value("Zeit", selected.date)).foregroundStyle(Color.secondary.opacity(0.4))
                    PointMark(x: .value("Zeit", selected.date), y: .value("Prozent", selected.percent))
                        .symbolSize(64)
                        .foregroundStyle(showsGradient ? Color(nsColor: UsageGradient.color(selected.percent)) : color)
                }
            }
            .chartXScale(domain: Date().addingTimeInterval(-86_400)...Date())
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) %") }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisValueLabel(format: Date.FormatStyle(locale: german).hour().minute())
                }
            }
            .chartXSelection(value: $state.selectedTime)
            .frame(height: 100)
        }
    }

    // MARK: Tokens

    @ViewBuilder
    private func tokens(_ statistics: TokenStatistics) -> some View {
        let days = statistics.days(range)
        let models = statistics.models(range)
        let total = days.reduce(0) { $0 + $1.tokens }
        let selected = state.selectedDay.flatMap { date in
            days.first { $0.day == Calendar.current.startOfDay(for: date) }
        }
        rangePicker
        HStack(alignment: .top) {
            tile("Heute", days.last?.tokens ?? 0)
            tile("\(range) Tage", total)
            tile("Ø pro Tag", total / range)
        }
        header("Tokens pro Tag", detail: selected.map {
            "\($0.day.formatted(Date.FormatStyle(locale: german).weekday(.abbreviated).day().month(.abbreviated))): \(compact($0.tokens))"
        })
        Chart(days) { day in
            BarMark(x: .value("Tag", day.day, unit: .day), y: .value("Tokens", day.tokens),
                    width: .fixed(range == 7 ? 22 : range == 14 ? 13 : 6))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                .foregroundStyle(color.opacity(selected == nil || selected == day ? 1 : 0.4))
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
                    ? Date.FormatStyle(locale: german).weekday(.abbreviated)
                    : Date.FormatStyle(locale: german).day().month(.twoDigits), centered: range == 7)
            }
        }
        .chartXSelection(value: $state.selectedDay)
        .frame(height: 110)

        if !models.isEmpty {
            header("Nach Modell", detail: nil)
            ranking(models, limit: 5, nameWidth: 84)
        }
        if !store.otherDevices.isEmpty {
            header("Nach Mac", detail: nil)
            ranking(statistics.devices(range), limit: 5, nameWidth: 120)
        }
        tokenNote
    }

    private var rangePicker: some View {
        Picker("Zeitraum", selection: $state.range) {
            Text("7 Tage").tag(7)
            Text("14 Tage").tag(14)
            Text("30 Tage").tag(30)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var tokenNote: some View {
        Text("Nur Claude Code auf \(store.otherDevices.isEmpty ? "diesem Mac" : "deinen \(store.otherDevices.count + 1) Macs"), ohne aus dem Cache gelesene Tokens.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func ranking(_ items: [NamedTokens], limit: Int, nameWidth: CGFloat) -> some View {
        VStack(spacing: 7) {
            ForEach(items.prefix(limit)) { rankingRow($0, max: items[0].tokens, nameWidth: nameWidth) }
            if items.count > limit {
                let rest = items.dropFirst(limit).reduce(0) { $0 + $1.tokens }
                rankingRow(NamedTokens(name: "Weitere (\(items.count - limit))", tokens: rest),
                           max: items[0].tokens, nameWidth: nameWidth)
            }
        }
    }

    // MARK: Projekte

    @ViewBuilder
    private func projects(_ statistics: TokenStatistics) -> some View {
        let projects = statistics.projects(range)
        rangePicker
        header("Tokens pro Projekt", detail: nil)
        if projects.isEmpty {
            Text("In diesem Zeitraum gab es keine Nutzung.").font(.caption).foregroundStyle(.secondary)
        } else {
            ranking(projects, limit: 8, nameWidth: 120)
        }
        tokenNote
    }

    // MARK: Aktivität nach Wochentag und Uhrzeit

    private static let weekdays = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]

    @ViewBuilder
    private func times(_ statistics: TokenStatistics) -> some View {
        let grid = statistics.heatmap()
        let highest = grid.joined().max() ?? 0
        header("Wann nutzt du Claude Code?", detail: state.hoveredCell.map {
            "\(Self.weekdays[$0[0]]) \($0[1])–\($0[1] + 1) Uhr: \(compact(grid[$0[0]][$0[1]]))"
        })
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<7, id: \.self) { day in
                HStack(spacing: 2) {
                    Text(Self.weekdays[day]).font(.caption).foregroundStyle(.secondary)
                        .frame(width: 20, alignment: .leading)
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
                Color.clear.frame(width: 22, height: 1)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text("\(hour) Uhr").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        HStack(spacing: 3) {
            Text("Wenig")
            ForEach(0..<5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2).fill(levelColor(level)).frame(width: 12, height: 12)
            }
            Text("Viel")
            Spacer()
            Text("Letzte 30 Tage")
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
        header("Woher kommt der Verbrauch?", detail: "Schätzung")
        if let estimate = store.estimate {
            let today = Calendar.current.startOfDay(for: Date())
            let start = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
            let rows = [("Heute", estimate.share(from: today)), ("7 Tage", estimate.share(from: start))]
            if rows.contains(where: { $0.1 != nil }) {
                ForEach(rows, id: \.0) { originRow($0.0, $0.1) }
                HStack(spacing: 12) {
                    legend(color, localLabel)
                    legend(Self.externalColor, "claude.ai und andere Geräte")
                }
                if let since = estimate.since, since > start {
                    Text("Daten seit \(since.formatted(Date.FormatStyle(locale: german).day().month(.wide)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                let progress = "\(min(estimate.segments, UsageEstimate.neededSegments)) von \(UsageEstimate.neededSegments)"
                Text("Sammelt noch Daten (\(progress) Messabschnitten). Dafür muss dein Limit noch etwas steigen.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var localLabel: String { store.otherDevices.isEmpty ? "Claude Code hier" : "Claude Code" }

    private static let externalColor = Color(nsColor: .systemGray)

    private func originRow(_ title: String, _ share: UsageEstimate.Share?) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 50, alignment: .leading)
            if let share {
                let external = share.externalPercent
                Text("≈ \(100 - external) %").monospacedDigit().frame(width: 48, alignment: .leading)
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
                Text("≈ \(external) %").monospacedDigit().frame(width: 48, alignment: .trailing)
            } else {
                Text("noch zu wenig Daten").foregroundStyle(.secondary)
                Spacer()
            }
        }
        .font(.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(share.map {
            "\(title), geschätzt \(100 - $0.externalPercent) Prozent \(localLabel), \($0.externalPercent) Prozent claude.ai und andere Geräte"
        } ?? "\(title), noch zu wenig Daten")
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rankingRow(_ model: NamedTokens, max: Int, nameWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(model.name).lineLimit(1).truncationMode(.middle).frame(width: nameWidth, alignment: .leading)
            Meter(fraction: Double(model.tokens) / Double(Swift.max(max, 1)), color: color)
            Text(compact(model.tokens)).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func tile(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(compact(value)).font(.title3).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("Symbol") {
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
            section("In der Menüleiste zeigen") {
                segmented("In der Menüleiste zeigen", $settings.menuContent, MenuContent.allCases, \.title)
                segmented("Welches Limit", $settings.menuSource, MenuSource.allCases, \.title)
                Toggle("Zeit bis zum Reset anzeigen", isOn: $settings.showCountdown)
                    .toggleStyle(.checkbox)
            }
            section("Mitteilungen") {
                HStack(spacing: 4) {
                    Toggle("Warnen bei", isOn: $settings.warnEnabled).toggleStyle(.checkbox)
                    Spacer()
                    ForEach(Settings.thresholdChoices, id: \.self) { value in
                        choice("Warnung bei \(value) %", selected: settings.thresholds.contains(value)) {
                            settings.thresholds.formSymmetricDifference([value])
                        } label: {
                            Text("\(value) %").font(.caption).monospacedDigit().frame(width: 36, height: 20)
                        }
                    }
                    .disabled(!settings.warnEnabled)
                    .opacity(settings.warnEnabled ? 1 : 0.4)
                }
                HStack {
                    Toggle("Melden, wenn wieder frei", isOn: $settings.announceReset).toggleStyle(.checkbox)
                    Spacer()
                    Button("Testen") { notifier.sendTest() }.controlSize(.small)
                }
                if let problem = notifier.problem {
                    Text(problem).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Systemeinstellungen öffnen",
                         destination: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        .font(.caption)
                }
            }
            section("Farbe") {
                HStack(spacing: 6) {
                    ForEach(ColorMode.allCases) { mode in
                        choice(mode.title, selected: settings.colorMode == mode) {
                            settings.colorMode = mode
                        } label: {
                            swatch(mode).frame(width: 28, height: 24)
                        }
                    }
                    Spacer()
                    Text(settings.colorMode.title).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                Toggle("Prozentzahl nach Verbrauch einfärben", isOn: $settings.tintPercent)
                    .toggleStyle(.checkbox)
                Toggle("Symbol in der Menüleiste einfärben", isOn: $settings.tintSymbol)
                    .toggleStyle(.checkbox)
            }
            section("Darstellung") {
                segmented("Darstellung", $settings.appearance, Appearance.allCases, \.title)
            }
            section("Aktualisieren alle … Minuten") {
                segmented("Intervall", $settings.intervalMinutes, Settings.intervals, \.description, id: \.self)
            }
            section("Mehrere Macs") {
                Toggle("Statistik über iCloud Drive teilen", isOn: $settings.syncEnabled)
                    .toggleStyle(.checkbox)
                if let problem = store.syncError {
                    Text(problem).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if settings.syncEnabled {
                    Text(syncStatus).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Beim Anmelden am Mac starten", isOn: Binding(
                get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }
            ))
            .toggleStyle(.checkbox)
            if let message = store.launchAtLoginError {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .font(.callout)
        .onAppear { notifier.refreshStatus() }
    }

    private var syncStatus: String {
        guard !store.otherDevices.isEmpty else {
            return "Noch kein anderer Mac gefunden. Schalte die Option auch dort ein."
        }
        return store.otherDevices.map { "\($0.name): Stand \(relativeTime($0.updated))" }.joined(separator: "\n")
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
        segmented(label, selection, values, title, id: \.self)
    }

    private func segmented<Value: Hashable>(
        _ label: String, _ selection: Binding<Value>, _ values: [Value],
        _ title: KeyPath<Value, String>, id: KeyPath<Value, Value>
    ) -> some View {
        Picker(label, selection: selection) {
            ForEach(values, id: id) { Text($0[keyPath: title]).tag($0) }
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
