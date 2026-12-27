//claude
import Foundation

/// Sprache der Oberfläche. Deutsch und Englisch stehen nebeneinander im Code, alle anderen in Languages/*.json.
enum Language: String, CaseIterable, Identifiable {
    case system, german, english, spanish, french, italian, portuguese, dutch, polish, turkish, japanese

    var id: String { rawValue }

    /// Jede Sprache steht so in der Liste, wie ihre Sprecher sie nennen.
    var title: String {
        switch self {
        case .system: return tr("System", "System")
        case .german: return "Deutsch"
        case .english: return "English"
        case .spanish: return "Español"
        case .french: return "Français"
        case .italian: return "Italiano"
        case .portuguese: return "Português (Brasil)"
        case .dutch: return "Nederlands"
        case .polish: return "Polski"
        case .turkish: return "Türkçe"
        case .japanese: return "日本語"
        }
    }

    /// Bestimmt Datum, Uhrzeit und Zahlen, wenn das System eine andere Sprache hat.
    var region: String {
        switch self {
        case .german: return "de_DE"
        case .system, .english: return "en_GB"
        case .spanish: return "es_ES"
        case .french: return "fr_FR"
        case .italian: return "it_IT"
        case .portuguese: return "pt_BR"
        case .dutch: return "nl_NL"
        case .polish: return "pl_PL"
        case .turkish: return "tr_TR"
        case .japanese: return "ja_JP"
        }
    }

    var code: String { String(region.prefix(2)) }

    /// Wird von den Einstellungen gesetzt.
    static var current: Language = .system {
        didSet {
            active = current.resolved
            table = active.loadTable()
        }
    }

    /// Die wirklich angezeigte Sprache, nie "system".
    private(set) static var active = Language.system.resolved
    /// Übersetzungen, Schlüssel ist der englische Text mit %1, %2 … für eingesetzte Werte.
    fileprivate static var table = active.loadTable()

    /// Nur Sprachen, deren Übersetzung wirklich mitgeliefert wird.
    static let choices = allCases.filter { [.system, .german, .english].contains($0) || !$0.loadTable().isEmpty }

    static var isGerman: Bool { active == .german }

    /// Nimmt die erste Sprache aus den Systemeinstellungen, die es hier gibt.
    private var resolved: Language {
        guard self == .system else { return self }
        for preferred in Locale.preferredLanguages {
            if let match = Self.choices.first(where: { $0 != .system && preferred.hasPrefix($0.code) }) { return match }
        }
        return .english
    }

    private func loadTable() -> [String: String] {
        if self == .german || self == .english { return [:] }
        // CLAUDE_USAGE_LANGUAGES ist nur für Tests gedacht.
        let folder = ProcessInfo.processInfo.environment["CLAUDE_USAGE_LANGUAGES"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.resourceURL?.appendingPathComponent("Languages")
        guard let file = folder?.appendingPathComponent("\(code).json"), let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}

/// Text, der sich seinen Aufbau merkt: "Version \(x) ist da" wird zu "Version %1 ist da" und dem Wert x.
/// So können Übersetzungen die Werte an eine andere Stelle setzen.
struct Phrase: ExpressibleByStringInterpolation {
    struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var format = ""
        fileprivate var values: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) { format += literal }
        mutating func appendInterpolation<Value>(_ value: Value) {
            values.append("\(value)")
            format += "%\(values.count)"
        }
    }

    let format: String
    private let values: [String]

    init(stringLiteral value: String) { (format, values) = (value, []) }
    init(stringInterpolation: StringInterpolation) { (format, values) = (stringInterpolation.format, stringInterpolation.values) }

    /// Setzt die Werte in den eigenen oder einen übersetzten Aufbau ein.
    func text(in translation: String? = nil) -> String {
        var result = "", rest = Substring(translation ?? format)
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            rest = rest[rest.index(after: mark)...]
            if let digit = rest.first?.wholeNumberValue, digit >= 1, digit <= values.count {
                result += values[digit - 1]
                rest = rest.dropFirst()
            } else {
                result += "%"
            }
        }
        return result + rest
    }
}

/// Deutscher und englischer Text. Andere Sprachen kommen aus der Tabelle, Fehlendes erscheint auf Englisch.
func tr(_ german: @autoclosure () -> Phrase, _ english: @autoclosure () -> Phrase) -> String {
    if Language.active == .german { return german().text() }
    let phrase = english()
    return phrase.text(in: Language.table[phrase.format])
}

var appLocale: Locale {
    let language = Language.active
    if language == .german { return Locale(identifier: language.region) }
    // Passt die Systemsprache, gilt ihr eigenes Uhrzeit- und Zahlenformat.
    return Locale.current.language.languageCode?.identifier == language.code ? .current : Locale(identifier: language.region)
}

func percentText(_ value: Int) -> String {
    switch Language.active {
    case .german: return "\(value) %"
    case .english: return "\(value)%"
    default: return (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(appLocale))
    }
}
func percentText(_ value: Double) -> String { percentText(Int(value.rounded())) }

func compact(_ value: Int) -> String {
    // Britisches Englisch schreibt "8m", das liest sich wie Meter.
    let locale = Language.active == .english ? Locale(identifier: "en_US") : appLocale
    return value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(locale))
}

func dollars(_ value: Double) -> String {
    let number = value.formatted(.number.precision(.fractionLength(value < 10 ? 2 : 0)).locale(appLocale))
    return tr("\(number) $", "$\(number)")
}

/// "20 % mehr als", "etwa so viel wie" oder "3,4-mal so viel wie". Danach folgt der Vergleichszeitraum.
/// In den übrigen Sprachen neutral "+20 %" oder "×3,4", weil sich dort keine Satzteile zusammensetzen lassen.
func changeText(_ new: Int, comparedTo old: Int) -> String? {
    guard old > 0 else { return nil }
    let ratio = Double(new) / Double(old)
    let percent = Int((abs(ratio - 1) * 100).rounded())
    let factor = ratio.formatted(.number.precision(.fractionLength(ratio < 10 ? 1 : 0)).locale(appLocale))
    guard Language.active == .german || Language.active == .english else {
        return ratio >= 3 ? "×\(factor)" : (percent == 0 ? "±" : ratio > 1 ? "+" : "−") + percentText(percent)
    }
    if ratio >= 3 { return tr("\(factor)-mal so viel wie", "\(factor) times as much as") }
    if percent == 0 { return tr("etwa so viel wie", "about as much as") }
    return ratio > 1 ? tr("\(percentText(percent)) mehr als", "\(percentText(percent)) more than")
        : tr("\(percentText(percent)) weniger als", "\(percentText(percent)) less than")
}
