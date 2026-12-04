import AppKit
import Foundation

/// Concrete resolved localization bundle language (§1.2).
enum ResolvedLanguage: String, Codable, CaseIterable, Identifiable {
    case en
    case zhHans = "zh-Hans"
    case zhHK = "zh-HK"
    case de

    var id: String { rawValue }

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    var contentLanguage: ContentLanguage {
        switch self {
        case .en: return .en
        case .zhHans: return .zhHans
        case .zhHK: return .zhHK
        case .de: return .de
        }
    }

    var nativeLabel: String {
        switch self {
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .zhHK: return "繁體中文"
        case .de: return "Deutsch"
        }
    }
}

/// Per-novel content language governing chapter filenames and headings (§3).
enum ContentLanguage: String, Codable, CaseIterable, Identifiable {
    case en
    case zhHans = "zh-Hans"
    case zhHK = "zh-HK"
    case de

    var id: String { rawValue }

    var nativeLabel: String {
        switch self {
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .zhHK: return "繁體中文"
        case .de: return "Deutsch"
        }
    }

    var displayName: String {
        switch self {
        case .en: return L10n.string("language.en")
        case .zhHans: return L10n.string("language.zhHans")
        case .zhHK: return L10n.string("language.zhHK")
        case .de: return L10n.string("language.de")
        }
    }
}

/// User-facing interface language preference stored in `UserDefaults` (§1.2).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case en
    case zhHans = "zh-Hans"
    case zhHK = "zh-HK"
    case de

    var id: String { rawValue }

    static let storageKey = "slywriter.ui.language"
    static let askContentLanguageKey = "slywriter.novel.askContentLanguage"
    static let defaultContentLanguageKey = "slywriter.novel.defaultContentLanguage"

    var label: String {
        switch self {
        case .system: return L10n.string("settings.language.system")
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .zhHK: return "繁體中文"
        case .de: return "Deutsch"
        }
    }

    static func currentSelection(defaults: UserDefaults = .standard) -> AppLanguage {
        guard let raw = defaults.string(forKey: storageKey),
              let parsed = AppLanguage(rawValue: raw) else {
            return .system
        }
        return parsed
    }

    static func currentResolved(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        resolve(override: currentSelection(defaults: defaults), preferredLanguages: preferredLanguages)
    }

    /// Maps `override` or system `preferredLanguages` to one of the four shipped bundles (§1.2).
    static func resolve(
        override: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        switch override {
        case .en: return .en
        case .zhHans: return .zhHans
        case .zhHK: return .zhHK
        case .de: return .de
        case .system:
            for tag in preferredLanguages {
                if let mapped = mapSystemLanguageTag(tag) {
                    return mapped
                }
            }
            return .en
        }
    }

    static func mapSystemLanguageTag(_ rawTag: String) -> ResolvedLanguage? {
        let lower = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }

        // Traditional Chinese variants all route to the zh-HK bundle (§1.2).
        if lower.hasPrefix("zh-hk")
            || lower.hasPrefix("zh-hant")
            || lower.hasPrefix("zh-tw")
            || lower.hasPrefix("zh-mo") {
            return .zhHK
        }
        if lower == "zh" || lower.hasPrefix("zh-hans") || lower.hasPrefix("zh-cn") || lower.hasPrefix("zh-sg") || lower.hasPrefix("zh-") {
            return .zhHans
        }
        if lower == "de" || lower.hasPrefix("de-") || lower.hasPrefix("de_") {
            return .de
        }
        if lower == "en" || lower.hasPrefix("en-") || lower.hasPrefix("en_") {
            return .en
        }
        return nil
    }

    static func syncAppleLanguagesForNextLaunch(selection: AppLanguage, defaults: UserDefaults = .standard) {
        if selection == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([selection.rawValue], forKey: "AppleLanguages")
        }
    }

    static func askContentLanguageOnCreate(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: askContentLanguageKey) == nil {
            return true
        }
        return defaults.bool(forKey: askContentLanguageKey)
    }

    static func defaultContentLanguage(defaults: UserDefaults = .standard) -> ContentLanguage {
        if let raw = defaults.string(forKey: defaultContentLanguageKey),
           let parsed = ContentLanguage(rawValue: raw) {
            return parsed
        }
        return L10n.launchResolvedLanguage.contentLanguage
    }
}

/// Central localization lookup backed by `Bundle.module` `.lproj` tables (§1.1–1.2).
enum L10n {
    /// Resolved once at process launch so UI, menus, and AppKit panels stay consistent until relaunch (§1.3).
    static let launchResolvedLanguage: ResolvedLanguage = AppLanguage.currentResolved()

    private static let resourceBundle: Bundle = {
        #if SWIFT_PACKAGE
        return Bundle.module
        #else
        return Bundle.main
        #endif
    }()

    static func bundle(for language: ResolvedLanguage = launchResolvedLanguage) -> Bundle {
        if let path = resourceBundle.path(forResource: language.rawValue, ofType: "lproj"),
           let localized = Bundle(path: path) {
            return localized
        }
        if let enPath = resourceBundle.path(forResource: "en", ofType: "lproj"),
           let enBundle = Bundle(path: enPath) {
            return enBundle
        }
        return resourceBundle
    }

    static func string(_ key: String, language: ResolvedLanguage = launchResolvedLanguage) -> String {
        bundle(for: language).localizedString(forKey: key, value: key, table: nil)
    }

    static func format(_ key: String, _ args: CVarArg...) -> String {
        let template = string(key)
        return String(format: template, locale: launchResolvedLanguage.locale, arguments: args)
    }

    static func format(language: ResolvedLanguage, _ key: String, _ args: CVarArg...) -> String {
        let template = string(key, language: language)
        return String(format: template, locale: language.locale, arguments: args)
    }

    @MainActor
    static func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", bundleURL.path]
        try? proc.run()
        NSApp.terminate(nil)
    }
}
