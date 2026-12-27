//claude
import Foundation

/// Sprache der Oberfläche. Beide Fassungen stehen direkt nebeneinander im Code.
enum Language: String, CaseIterable, Identifiable {
    case system, german, english

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .german: return "Deutsch"
        case .english: return "English"
        }
    }

    /// Wird von den Einstellungen gesetzt.
    static var current: Language = .system

    static var isGerman: Bool {
        switch current {
        case .german: return true
        case .english: return false
        case .system: return Locale.preferredLanguages.first?.hasPrefix("de") ?? false
        }
    }
}

func tr(_ german: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    Language.isGerman ? german() : english()
}

var appLocale: Locale {
    if Language.isGerman { return Locale(identifier: "de_DE") }
    // Englische Systeme behalten ihr eigenes Uhrzeit- und Zahlenformat.
    return Locale.current.language.languageCode == .english ? .current : Locale(identifier: "en_GB")
}

func percentText(_ value: Int) -> String { tr("\(value) %", "\(value)%") }
func percentText(_ value: Double) -> String { percentText(Int(value.rounded())) }

func compact(_ value: Int) -> String {
    // Britisches Englisch schreibt "8m", das liest sich wie Meter.
    let locale = Language.isGerman ? appLocale : Locale(identifier: "en_US")
    return value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(locale))
}

func dollars(_ value: Double) -> String {
    let number = value.formatted(.number.precision(.fractionLength(value < 10 ? 2 : 0)).locale(appLocale))
    return tr("\(number) $", "$\(number)")
}

/// "20 % mehr als", "etwa so viel wie" oder "3,4-mal so viel wie". Danach folgt der Vergleichszeitraum.
func changeText(_ new: Int, comparedTo old: Int) -> String? {
    guard old > 0 else { return nil }
    let ratio = Double(new) / Double(old)
    let percent = Int((abs(ratio - 1) * 100).rounded())
    if ratio >= 3 {
        let factor = ratio.formatted(.number.precision(.fractionLength(ratio < 10 ? 1 : 0)).locale(appLocale))
        return tr("\(factor)-mal so viel wie", "\(factor) times as much as")
    }
    if percent == 0 { return tr("etwa so viel wie", "about as much as") }
    return ratio > 1 ? tr("\(percentText(percent)) mehr als", "\(percentText(percent)) more than")
        : tr("\(percentText(percent)) weniger als", "\(percentText(percent)) less than")
}
