import Foundation

/// Location names in the current language. The UID table has only Ukrainian names.
/// English names: the official names of oblasts, and the national transliteration
/// (Cabinet of Ministers resolution No. 55 of 27.01.2010) for raions, hromadas and cities.
extension AlertLocation {
    /// The full name: "Mykolaiv Oblast", "Mykolaivskyi Raion", "Mykolaiv Hromada".
    public var displayName: String {
        guard L10n.lang == .en else { return name }
        if let english = Self.englishNames[uid] { return english }
        return Self.englishTerms(name)
    }

    /// The short name: "Mykolaiv" instead of "Mykolaiv and Mykolaivska Hromada".
    public var displayShortName: String {
        guard L10n.lang == .en else { return shortName }
        if let english = Self.englishNames[uid] { return english }
        if shortName.hasPrefix("м. ") { return Transliteration.latin(String(shortName.dropFirst(3))) }
        return Self.englishTerms(shortName)
    }

    /// Transliterates the name and changes the Ukrainian terms to English terms.
    static func englishTerms(_ name: String) -> String {
        var s = name
        let terms = [
            ("територіальна громада", "Hromada"), ("ТГ", "Hromada"),
            ("район", "Raion"), ("область", "Oblast"), (" та ", " and "),
        ]
        for (uk, en) in terms { s = s.replacingOccurrences(of: uk, with: "\u{1}\(en)\u{2}") }
        if s.hasPrefix("м. ") { s = String(s.dropFirst(3)) }
        // Transliterate only the parts outside the markers.
        var out = ""
        var chunk = ""
        var inTerm = false
        for ch in s {
            switch ch {
            case "\u{1}": out += Transliteration.latin(chunk); chunk = ""; inTerm = true
            case "\u{2}": out += chunk; chunk = ""; inTerm = false
            default: chunk.append(ch)
            }
        }
        out += inTerm ? chunk : Transliteration.latin(chunk)
        return out
    }

    /// The official English names of oblasts and cities with special status.
    static let englishNames: [Int: String] = [
        4: "Vinnytsia Oblast", 8: "Volyn Oblast", 9: "Dnipropetrovsk Oblast", 28: "Donetsk Oblast",
        10: "Zhytomyr Oblast", 11: "Zakarpattia Oblast", 12: "Zaporizhzhia Oblast", 13: "Ivano-Frankivsk Oblast",
        14: "Kyiv Oblast", 15: "Kirovohrad Oblast", 16: "Luhansk Oblast", 27: "Lviv Oblast",
        17: "Mykolaiv Oblast", 18: "Odesa Oblast", 19: "Poltava Oblast", 5: "Rivne Oblast",
        20: "Sumy Oblast", 21: "Ternopil Oblast", 22: "Kharkiv Oblast", 23: "Kherson Oblast",
        3: "Khmelnytskyi Oblast", 24: "Cherkasy Oblast", 26: "Chernivtsi Oblast", 25: "Chernihiv Oblast",
        29: "Autonomous Republic of Crimea", 31: "Kyiv", 30: "Sevastopol",
    ]
}

extension AlertLocations {
    /// "Mykolaivskyi Raion, Mykolaiv Oblast" in the current language.
    public func displayContext(of uid: Int) -> String {
        chain(uid).dropFirst().map(\.displayName).joined(separator: ", ")
    }
}

/// The national transliteration from Ukrainian to Latin (resolution No. 55 of 27.01.2010).
public enum Transliteration {
    public static func latin(_ text: String) -> String {
        var out = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            let lower = Character(ch.lowercased())
            let wordStart = i == 0 || !(chars[i - 1].isLetter || chars[i - 1] == "'" || chars[i - 1] == "’" || chars[i - 1] == "ʼ")
            let previous = i > 0 ? Character(chars[i - 1].lowercased()) : " "
            var latin: String
            switch lower {
            case "є": latin = wordStart ? "ye" : "ie"
            case "ї": latin = wordStart ? "yi" : "i"
            case "й": latin = wordStart ? "y" : "i"
            case "ю": latin = wordStart ? "yu" : "iu"
            case "я": latin = wordStart ? "ya" : "ia"
            // "зг" is "zgh", so that it is not read as "zh".
            case "г": latin = previous == "з" ? "gh" : "h"
            default:
                guard let l = table[lower] else { out.append(ch); continue }
                latin = l
            }
            if ch.isUppercase, let first = latin.first {
                latin = first.uppercased() + latin.dropFirst()
            }
            out += latin
        }
        return out
    }

    private static let table: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "ґ": "g", "д": "d", "е": "e", "ж": "zh", "з": "z",
        "и": "y", "і": "i", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p",
        "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch",
        "ш": "sh", "щ": "shch", "ь": "", "'": "", "’": "", "ʼ": "",
    ]
}
