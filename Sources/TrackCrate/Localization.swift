import Foundation
import Observation

/// The native app and its background services share the same per-app choice.
/// Only interface copy goes through this table. Persisted IDs, search terms,
/// song titles and text supplied by the user are never looked up as keys.
enum AppLanguage: String, CaseIterable {
    case system, chinese, english

    var label: String {
        switch self {
        case .system: L("跟随系统")
        case .chinese: "简体中文"
        case .english: "English"
        }
    }

    var useEnglish: Bool {
        switch self {
        case .english: true
        case .chinese: false
        case .system: Bundle.preferredLocalizations(from: ["en", "zh-Hans"]).first != "zh-Hans"
        }
    }
}

final class InterfaceLanguage: Observable {
    private let registrar = ObservationRegistrar()
    static let shared = InterfaceLanguage()
    private static let key = "interfaceLanguage"
    private static let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init(url:))

    var choice: AppLanguage {
        get {
            registrar.access(self, keyPath: \.choice)
            return UserDefaults.standard.string(forKey: Self.key).flatMap(AppLanguage.init) ?? .system
        }
        set {
            registrar.withMutation(of: self, keyPath: \.choice) { UserDefaults.standard.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    var english: Bool { Self.english != nil && choice.useEnglish }
    /// For dates, which are written in the language around them.
    var locale: Locale { Locale(identifier: english ? "en_US" : "zh_CN") }

    func text(_ key: String, values: [String] = []) -> String {
        let translation = english ? Self.english : nil
        var format = translation?.localizedString(forKey: key, value: key, table: nil) ?? key
        guard !values.isEmpty else { return format }
        // Look up the singular form before substituting any user text.
        if let translation {
            for index in values.indices where values[index] == "1" {
                let singular = key + " [one:\(index + 1)]"
                format = translation.localizedString(forKey: singular, value: format, table: nil)
            }
        }
        return format.replacing(/\$([1-9][0-9]*)/) { match in
            guard let n = Int(match.1), values.indices.contains(n - 1) else { return String(match.0) }
            return values[n - 1]
        }
    }
}

/// Positional substitutions allow translators to reorder values. The format
/// is compiled from string literals, never parsed out of a rendered title.
struct InterfaceText: ExpressibleByStringInterpolation {
    var key: String
    var values: [String] = []

    init(stringLiteral value: String) { key = value }
    init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        values = stringInterpolation.values
    }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var values = [String]()
        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity)
            values.reserveCapacity(interpolationCount)
        }
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation<T>(_ value: T) {
            values.append(String(describing: value))
            key += "$\(values.count)"
        }
    }
}

func L(_ text: InterfaceText) -> String {
    InterfaceLanguage.shared.text(text.key, values: text.values)
}
