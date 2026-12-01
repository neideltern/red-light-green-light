import Foundation
import os

/// The language of the interface, widgets and notifications.
public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case system, uk, en
}

/// Time format.
public enum TimeFormat: String, Codable, CaseIterable, Sendable {
    case system, h24, h12
}

/// General app settings (shared with the widget through the App Group).
public struct Preferences: Codable, Hashable, Sendable {
    public var language: AppLanguage = .system
    public var timeFormat: TimeFormat = .system

    public init(language: AppLanguage = .system, timeFormat: TimeFormat = .system) {
        self.language = language
        self.timeFormat = timeFormat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        language = (try? c.decode(AppLanguage.self, forKey: .language)) ?? .system
        timeFormat = (try? c.decode(TimeFormat.self, forKey: .timeFormat)) ?? .system
    }
}

/// The language that we use for the texts.
public enum Lang: String, Sendable {
    case uk, en
}

/// The current language and time format. The app sets them at start and when the settings change.
/// The widget sets them at the start of each timeline (`L10n.load(from:)`).
public enum L10n {
    private static let state = OSAllocatedUnfairLock(initialState: Preferences())

    public static var preferences: Preferences {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    public static func load(from store: SharedStore) {
        preferences = store.loadPreferences()
    }

    /// Language: the selected one, or the system language if it is Ukrainian or English. If not, Ukrainian.
    public static var lang: Lang {
        switch preferences.language {
        case .uk: return .uk
        case .en: return .en
        case .system: return systemLang
        }
    }

    static var systemLang: Lang {
        for id in Locale.preferredLanguages {
            let code = Locale(identifier: id).language.languageCode?.identifier
            if code == "uk" { return .uk }
            if code == "en" { return .en }
        }
        return .uk
    }

    /// 24-hour format: the selected one, or the system format. If we cannot find it, 24 hours.
    public static var uses24h: Bool {
        switch preferences.timeFormat {
        case .h24: return true
        case .h12: return false
        case .system:
            guard let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) else { return true }
            return !pattern.contains("a")
        }
    }

    /// The locale for date and time controls: the app language and the app time format.
    public static var locale: Locale {
        var c = Locale.Components(languageCode: lang == .en ? .english : .ukrainian,
                                  languageRegion: lang == .en ? .unitedStates : .ukraine)
        c.hourCycle = uses24h ? .zeroToTwentyThree : .oneToTwelve
        return Locale(components: c)
    }

    /// The text in the current language.
    public static func t(_ uk: String, _ en: String) -> String { lang == .en ? en : uk }
}

/// The short form of `L10n.t`.
public func tr(_ uk: String, _ en: String) -> String { L10n.t(uk, en) }
