import Foundation

/// One finished source sentence for `terms.analyze` (会后确认). `language` is a dictionary language code or
/// "auto"; `nameSpellings` are the names the page found when the whole sentence is a list of Chinese names.
public struct SessionTermRequestRow: Equatable, Sendable {
    public let text: String
    public let language: String
    public let nameSpellings: [String]

    public init(text: String, language: String, nameSpellings: [String] = []) {
        self.text = text
        self.language = language
        self.nameSpellings = nameSpellings
    }
}

/// The category NLTagger gave a name; the page labels them 人名 / 地名 / 机构名.
public enum SessionTermKind: String, Sendable {
    case person
    case place
    case organization
}

/// Parsing and limits of `terms.analyze` (pure, platform-free). The page sends at most 32 rows per request
/// (the App's batch size); a longer sentence is not a caption and is refused rather than truncated.
public enum SessionTermRows {
    public static let maxRows = 32
    public static let maxTextCharacters = 2000
    public static let maxNameSpellings = 8
    static let languagePattern = try! NSRegularExpression(pattern: "^(?:auto|[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})*)$")

    public static func parse(_ raw: Any?) throws -> [SessionTermRequestRow] {
        guard let list = raw as? [Any] else {
            throw ControlParseError(code: "bad_command", message: "terms.analyze needs array 'rows'")
        }
        guard list.count <= maxRows else {
            throw ControlParseError(code: "bad_command", message: "terms.analyze takes at most \(maxRows) rows")
        }
        return try list.map { item in
            guard let row = item as? [String: Any], let text = row["text"] as? String else {
                throw ControlParseError(code: "bad_command", message: "terms.analyze row needs string 'text'")
            }
            guard text.count <= maxTextCharacters else {
                throw ControlParseError(code: "bad_command", message: "terms.analyze text longer than \(maxTextCharacters)")
            }
            let rawLanguage = (row["language"] as? String) ?? "auto"
            let language = rawLanguage.isEmpty ? "auto" : rawLanguage
            let range = NSRange(language.startIndex..., in: language)
            guard languagePattern.firstMatch(in: language, range: range) != nil else {
                throw ControlParseError(code: "bad_command", message: "terms.analyze bad language")
            }
            let names = ((row["nameSpellings"] as? [Any]) ?? []).compactMap { $0 as? String }
                .filter { !$0.isEmpty && $0.count <= 4 }
            return SessionTermRequestRow(text: text, language: language, nameSpellings: Array(names.prefix(maxNameSpellings)))
        }
    }
}
