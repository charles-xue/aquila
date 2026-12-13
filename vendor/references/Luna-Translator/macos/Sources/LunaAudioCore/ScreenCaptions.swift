import Foundation

public enum SubtitleBackdropSizing: String, Sendable { case content, fixed }
public enum SubtitleScreenMode: String, Sendable { case bottom, fullscreen }

public struct SubtitleScreenOverride: Equatable, Sendable {
    public static let maxScreens = 16
    public var language: String?
    public var mode: SubtitleScreenMode

    public init(language: String? = nil, mode: SubtitleScreenMode = .bottom) {
        self.language = language
        self.mode = mode
    }

    static func parse(_ json: [String: Any]) -> [String: Self] {
        var overrides: [String: Self] = [:]
        for (id, value) in json {
            guard let uuid = UUID(uuidString: id), let fields = value as? [String: Any] else { continue }
            let language = (fields["language"] as? String).flatMap { code in
                code.range(of: #"^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,2}$"#, options: .regularExpression) == nil ? nil : code
            }
            let mode = (fields["mode"] as? String).flatMap(SubtitleScreenMode.init(rawValue:)) ?? .bottom
            if language != nil || mode != .bottom { overrides[uuid.uuidString] = Self(language: language, mode: mode) }
            if overrides.count == maxScreens { break }
        }
        return overrides
    }

    /// An unavailable assignment follows the primary stack. A language with pending text keeps its own line.
    public static func project(_ snapshot: CaptionSnapshot, language: String?) -> CaptionSnapshot {
        guard let language, snapshot.screenLanguages.contains(language) else {
            guard snapshot.isMeeting, !snapshot.screenLanguages.isEmpty else { return snapshot }
            var primary = snapshot
            primary.rows = snapshot.rows.filter(BilingualHold.hasText)
            return primary
        }
        var projected = snapshot
        projected.stackedExtraCount = 0
        projected.rows = snapshot.rows.map { row in
            var result = row
            let translation = row.screenTranslations.first { $0.language == language }
            result.translation = translation?.text ?? ""
            result.translationDone = translation?.done ?? false
            result.translations = []
            if let source = row.screenSource {
                result.source = snapshot.display != .source && source.language == language ? "" : source.text
            }
            return result
        }
        return projected
    }
}

public struct FullscreenCaptionExit: Equatable, Sendable {
    public let sessionId: String
    public let screens: Set<String>

    init?(json: [String: Any]) {
        guard let sessionId = json["sessionId"] as? String, !sessionId.isEmpty,
              let screens = json["screens"] as? [String] else { return nil }
        self.sessionId = sessionId
        self.screens = Set(screens.prefix(SubtitleScreenOverride.maxScreens).compactMap(IslandScreenTarget.normalizedUUID))
    }
}

/// Full-frame presentation metrics. Size follows the shorter dimension so portrait displays also keep wide margins.
public struct FullscreenCaptionLayout: Equatable, Sendable {
    public let frame: CGRect
    public let fontSize: CGFloat
    public let textWidth: CGFloat
    public static func lineHeight(for fontSize: CGFloat) -> CGFloat { (fontSize * 1.25).rounded(.up) }
    public static let recentRows = 3

    public init(screenFrame: CGRect) {
        frame = screenFrame
        fontSize = min(112, max(18, (min(frame.width, frame.height) * 0.068).rounded()))
        textWidth = frame.width * 0.84
    }

    public static func isLive(_ snapshot: CaptionSnapshot) -> Bool {
        guard !snapshot.sessionId.isEmpty else { return false }
        switch snapshot.status {
        case .connecting, .recording, .paused, .processing: return true
        case .idle, .finished, .error: return false
        }
    }

    public static func recent(_ snapshot: CaptionSnapshot) -> [CaptionRow] {
        Array(snapshot.rows.filter { row in
            let hasTranslation = BilingualHold.hasTranslation(row) || !extraLines(for: row, display: snapshot.display).isEmpty
            switch snapshot.display {
            case .source: return BilingualHold.hasSource(row)
            case .translation: return hasTranslation
            case .bilingual: return BilingualHold.hasSource(row) || hasTranslation
            }
        }.suffix(recentRows))
    }

    public static func extraLines(for row: CaptionRow, display: IslandDisplay) -> [String] {
        guard display != .source else { return [] }
        return SubtitleContent.extras(row).filter { !$0.isEmpty }
    }
}
