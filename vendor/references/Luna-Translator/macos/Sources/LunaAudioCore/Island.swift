import Foundation

// Captions "island" wire models (PROTOCOL.md § Island). They mirror the
// core bridge contract in packages/core/src/desktopBridge.ts:
// DesktopCaptionRow / DesktopCaptionSnapshot / DesktopIslandAction.
// Decoding is lenient on purpose: a newer page must never break an older
// helper's overlay (unknown enum values fall back, malformed rows are skipped).

public enum IslandDisplay: String, Equatable, Sendable, CaseIterable {
    case source
    case translation
    case bilingual
}

public enum IslandStatus: String, Equatable, Sendable {
    case idle, connecting, recording, paused, processing, finished, error
}

public enum CaptionOrigin: String, Equatable, Sendable {
    case system
    case microphone

    /// Badge text shown on caption cards (Simplified-Chinese source).
    public var label: String {
        switch self {
        case .system: return "电脑声音"
        case .microphone: return "麦克风"
        }
    }

    public func label(_ locale: UILocale) -> String { Strings.text(label, locale) }
}

/// 多语言字幕 (capability `captionLanguages`): one translation language of a row as the page sends it
/// (DesktopCaptionRow.translations). `label` is the page's short tag in the UI language (英 / EN).
public struct CaptionTranslation: Equatable, Sendable {
    public var language: String
    public var label: String
    public var text: String
    public var done: Bool

    public static let maxEntries = 3
    public static let maxLabelLength = 16

    public init(language: String, label: String, text: String, done: Bool) {
        self.language = language
        self.label = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLabelLength))
        self.text = text
        self.done = done
    }

    /// Lenient: nil when not an object or without a language code; other fields default.
    public init?(json: Any) {
        guard let dict = json as? [String: Any],
              let language = (dict["language"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !language.isEmpty else { return nil }
        self.init(language: language, label: dict["label"] as? String ?? "", text: dict["text"] as? String ?? "",
                  done: parseBool(dict["done"]) ?? false)
    }

    /// The valid entries of a row (first entry per language, at most `maxEntries`); fewer than two = a plain row ([]).
    public static func list(json: Any?, max: Int = maxEntries, requirePrimary: Bool = true) -> [CaptionTranslation] {
        var out: [CaptionTranslation] = []
        for (index, entry) in (json as? [Any] ?? []).enumerated() {
            // The first entry is the primary (it labels `translation`): without it the row stays plain.
            guard let parsed = CaptionTranslation(json: entry) else { if requirePrimary && index == 0 { return [] }; continue }
            guard !out.contains(where: { $0.language == parsed.language }) else { continue }
            out.append(parsed)
            if out.count == max { break }
        }
        return !requirePrimary || out.count > 1 ? out : []
    }
}

public struct CaptionRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var source: String
    public var translation: String
    public var sourceDone: Bool
    public var translationDone: Bool
    public var origin: CaptionOrigin?
    /// The source audio is AI-synthesised (e.g. another app's TTS).
    public var synthetic: Bool
    /// Meeting speaker name (≤ 64 characters); the bottom subtitles show 「名字：」 before the line.
    public var speaker: String?
    /// 多语言字幕 (capability `captionLanguages`): every shown translation language, primary first (its text is
    /// `translation`); [] = one language (older pages, older rows, or nothing picked).
    public var translations: [CaptionTranslation]
    public var screenTranslations: [CaptionTranslation]
    public var screenSource: CaptionTranslation?

    public static let maxSpeakerLength = 64

    public init(id: String, source: String, translation: String, sourceDone: Bool, translationDone: Bool,
                origin: CaptionOrigin? = nil, synthetic: Bool = false, speaker: String? = nil,
                translations: [CaptionTranslation] = [], screenTranslations: [CaptionTranslation] = [],
                screenSource: CaptionTranslation? = nil) {
        self.screenTranslations = screenTranslations
        self.screenSource = screenSource
        self.translations = translations.count > 1 ? Array(translations.prefix(CaptionTranslation.maxEntries)) : []
        self.id = id
        self.source = source
        self.translation = translation
        self.sourceDone = sourceDone
        self.translationDone = translationDone
        self.origin = origin
        self.synthetic = synthetic
        self.speaker = speaker.flatMap(Self.cleanSpeaker)
    }

    /// Trimmed, capped at 64 characters; empty → nil.
    public static func cleanSpeaker(_ raw: String) -> String? {
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxSpeakerLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// nil when the entry is not an object or carries no usable id.
    public init?(json: Any) {
        guard let dict = json as? [String: Any] else { return nil }
        let id: String
        if let string = dict["id"] as? String, !string.isEmpty {
            id = string
        } else if let number = dict["id"] as? NSNumber {
            id = number.stringValue
        } else {
            return nil
        }
        self.init(
            id: id,
            source: dict["source"] as? String ?? "",
            translation: dict["translation"] as? String ?? "",
            sourceDone: (dict["sourceDone"] as? Bool) ?? false,
            translationDone: (dict["translationDone"] as? Bool) ?? false,
            origin: (dict["origin"] as? String).flatMap(CaptionOrigin.init(rawValue:)),
            synthetic: (dict["synthetic"] as? Bool) ?? false,
            speaker: dict["speaker"] as? String,
            // Lenient: malformed entries are skipped; an older helper never reads the field at all.
            translations: CaptionTranslation.list(json: dict["translations"]),
            screenTranslations: CaptionTranslation.list(json: dict["screenTranslations"], max: SubtitleScreenOverride.maxScreens, requirePrimary: false),
            screenSource: dict["screenSource"].flatMap(CaptionTranslation.init(json:))
        )
    }

    /// The primary translation's label (only when several languages are shown).
    public var primaryLabel: String? {
        guard translations.count > 1, let label = translations.first?.label, !label.isEmpty else { return nil }
        return label
    }

    /// The extra (non-primary) languages, in the order the user picked them.
    public var extraTranslations: [CaptionTranslation] { translations.count > 1 ? Array(translations.dropFirst()) : [] }
}

/// What is captioned (DesktopCaptionSnapshot.kind); nil = solo / conversation (older pages).
public enum CaptionKind: String, Equatable, Sendable {
    case solo, conversation, meeting
}

/// My microphone in a meeting (DesktopCaptionSnapshot.microphone): the island's capsule and 开麦 / 关麦 button.
public enum MeetingMicrophone: String, Equatable, Sendable, CaseIterable {
    case on, off
    /// Everyone muted by the host: I may only raise my hand.
    case locked
    /// My hand is up (举手 pending).
    case requested

    /// Capsule text (iOS PiP wording 已开麦 / 已闭麦).
    public var label: String {
        switch self {
        case .on: return "已开麦"
        case .off: return "已闭麦"
        case .locked: return "全体禁言中"
        case .requested: return "已举手"
        }
    }

    /// The microphone button's title.
    public var buttonLabel: String {
        switch self {
        case .on: return "关麦"
        case .off: return "开麦"
        case .locked: return "举手"
        case .requested: return "已举手"
        }
    }

    /// Tooltip / accessibility label of the microphone button.
    public var buttonHelp: String {
        switch self {
        case .on: return "关闭麦克风"
        case .off: return "打开麦克风"
        case .locked: return "全体禁言中，举手申请发言"
        case .requested: return "已举手，等待主持人同意"
        }
    }

    public func label(_ locale: UILocale) -> String { Strings.text(label, locale) }
    public func buttonLabel(_ locale: UILocale) -> String { Strings.text(buttonLabel, locale) }
    public func buttonHelp(_ locale: UILocale) -> String { Strings.text(buttonHelp, locale) }

    /// pause closes the microphone, resume opens it (the page turns it into 举手 while locked); nothing while the hand is up.
    public var action: IslandAction? {
        switch self {
        case .on: return .pause
        case .off, .locked: return .resume
        case .requested: return nil
        }
    }

    public var symbol: String {
        switch self {
        case .on: return "mic.fill"
        case .off: return "mic.slash.fill"
        case .locked: return "hand.raised"
        case .requested: return "hand.raised.fill"
        }
    }

    /// A page without the field: a meeting snapshot's status says whether the microphone is open.
    public static func from(status: IslandStatus) -> MeetingMicrophone {
        status == .paused ? .off : .on
    }
}

public struct CaptionSnapshot: Equatable, Sendable {
    /// The contract sends at most 6 rows (newest last); extra rows are trimmed from the front.
    public static let maxRows = 6

    public var sessionId: String
    public var status: IslandStatus
    public var elapsedMs: Int
    public var display: IslandDisplay
    public var ttsEnabled: Bool
    public var rows: [CaptionRow]
    public var screenLanguages: [String]
    public var stackedExtraCount: Int?
    /// Optional (newer pages): nil = solo / conversation as before.
    public var kind: CaptionKind?
    /// Meeting only (dropped for other kinds).
    public var microphone: MeetingMicrophone?
    /// 第21条 (capability `meetingMini`), meeting only: the code as the page shows it (「016 002 852」), ≤ 32 characters.
    public var meetingCode: String?
    /// 第21条, meeting only: my open microphone hears me now (the mini window's 正在说话).
    public var speaking: Bool

    public static let maxMeetingCodeLength = 32

    /// 多语言字幕: the most extra languages any row carries (0 = one language); sizes the closed island strip and
    /// the bottom subtitles' window.
    public var extraLanguageCount: Int { rows.map { $0.extraTranslations.count }.max() ?? 0 }

    public init(sessionId: String = "", status: IslandStatus = .idle, elapsedMs: Int = 0,
                display: IslandDisplay = .bilingual, ttsEnabled: Bool = false, rows: [CaptionRow] = [],
                kind: CaptionKind? = nil, microphone: MeetingMicrophone? = nil,
                meetingCode: String? = nil, speaking: Bool = false, screenLanguages: [String] = [],
                stackedExtraCount: Int? = nil) {
        self.sessionId = sessionId
        self.status = status
        self.elapsedMs = max(0, elapsedMs)
        self.display = display
        self.ttsEnabled = ttsEnabled
        self.rows = Array(rows.suffix(Self.maxRows))
        self.screenLanguages = Array(screenLanguages.prefix(SubtitleScreenOverride.maxScreens))
        self.stackedExtraCount = stackedExtraCount.flatMap { (0..<CaptionTranslation.maxEntries).contains($0) ? $0 : nil }
        self.kind = kind
        self.microphone = kind == .meeting ? microphone : nil
        let code = meetingCode.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxMeetingCodeLength)) }
        self.meetingCode = kind == .meeting && code?.isEmpty == false ? code : nil
        self.speaking = kind == .meeting && speaking
    }

    public var isMeeting: Bool { kind == .meeting }

    /// A meeting goes on while my microphone is closed (status paused): captions keep flowing, the timer keeps running.
    public var meetingLive: Bool { isMeeting && (status == .recording || status == .paused) }

    /// The meeting microphone to show: the page's field, else derived from the status; nil outside a live meeting.
    public var effectiveMicrophone: MeetingMicrophone? {
        guard meetingLive else { return nil }
        return microphone ?? MeetingMicrophone.from(status: status)
    }

    public static let empty = CaptionSnapshot()

    public init(json: Any) throws {
        guard let dict = json as? [String: Any] else {
            throw ControlParseError(code: "bad_command", message: "island.update needs object 'snapshot'")
        }
        let rows = (dict["rows"] as? [Any] ?? []).compactMap(CaptionRow.init(json:))
        self.init(
            sessionId: dict["sessionId"] as? String ?? "",
            status: (dict["status"] as? String).flatMap(IslandStatus.init(rawValue:)) ?? .idle,
            elapsedMs: (dict["elapsedMs"] as? NSNumber)?.intValue ?? 0,
            display: (dict["display"] as? String).flatMap(IslandDisplay.init(rawValue:)) ?? .bilingual,
            ttsEnabled: (dict["ttsEnabled"] as? Bool) ?? false,
            rows: rows,
            // Lenient like every other field: an unknown kind / microphone is ignored.
            kind: (dict["kind"] as? String).flatMap(CaptionKind.init(rawValue:)),
            microphone: (dict["microphone"] as? String).flatMap(MeetingMicrophone.init(rawValue:)),
            meetingCode: dict["meetingCode"] as? String,
            speaking: parseBool(dict["speaking"]) ?? false,
            screenLanguages: dict["screenLanguages"] as? [String] ?? [],
            stackedExtraCount: parseFiniteNumber(dict["stackedExtraCount"]).flatMap(Int.init(exactly:))
        )
    }
}

/// Width preset of the top island (D7, capability `islandWidth`), same names as the
/// bottom subtitles' `SubtitleWidth`. `standard` is today's size; the factor scales the
/// caption strip of the closed island and the opened panel (never below the notch).
public enum IslandWidth: String, Equatable, Sendable, CaseIterable {
    case narrow, standard, wide

    /// Multiplier on today's widths (closed caption strip and opened panel).
    public var factor: CGFloat {
        switch self {
        case .narrow: return 0.8
        case .standard: return 1.0
        case .wide: return 1.3
        }
    }

    /// Menu label (Strings key), same words as the bottom subtitles' width presets on the settings page.
    public var label: String {
        switch self {
        case .narrow: return "窄"
        case .standard: return "标准"
        case .wide: return "宽"
        }
    }
}

/// 第22条 (capability `islandPlacement`): where the top island sits. `top` is today's island hanging from the notch
/// (or the centre pill); `topLeft` / `topRight` are a rounded card just below the menu bar, 12 pt in from the side
/// and 6 pt down (no notch ears, notch-less header and widths).
public enum IslandPlacement: String, Equatable, Sendable, CaseIterable {
    case top, topLeft, topRight

    /// Menu label (Strings key); the settings page and the tray use the same words.
    public var label: String {
        switch self {
        case .top: return "顶部居中"
        case .topLeft: return "左上"
        case .topRight: return "右上"
        }
    }

    /// The island hangs from the screen top through the notch (today's look); false for the corner cards.
    public var isCentred: Bool { self == .top }

    /// Corner card: gap to the screen side and below the menu bar.
    public static let cornerSideInset: CGFloat = 12
    public static let cornerTopGap: CGFloat = 6
}

/// 第22条 M17 (capability `islandScreen`): the display the top island uses when several are connected.
/// `followMain` (default, wire `"main"`) is the menu-bar display (NSScreen.screens.first) and moves with it when the
/// main display changes; `display(uuid)` is a display the user picked, named by its CGDisplay UUID (stable across
/// reconnects and reboots, unlike the CGDirectDisplayID). A picked display that is not connected falls back to the
/// menu-bar display; it is used again as soon as it reconnects.
public enum IslandScreenTarget: Equatable, Sendable {
    case followMain
    case display(String)

    public static let followMainWire = "main"

    /// Lenient: `"main"` or a UUID string (8-4-4-4-12 hex, any case; kept upper-case like CFUUIDCreateString);
    /// anything else is nil (the current target is kept).
    public init?(wire: Any?) {
        guard let raw = wire as? String else { return nil }
        if raw == Self.followMainWire {
            self = .followMain
            return
        }
        guard let uuid = Self.normalizedUUID(raw) else { return nil }
        self = .display(uuid)
    }

    public var wireValue: String {
        switch self {
        case .followMain: return Self.followMainWire
        case let .display(uuid): return uuid
        }
    }

    /// Upper-case 8-4-4-4-12 hex UUID, or nil.
    public static func normalizedUUID(_ raw: String) -> String? {
        let upper = raw.uppercased()
        let groups = upper.split(separator: "-", omittingEmptySubsequences: false)
        guard groups.map(\.count) == [8, 4, 4, 4, 12],
              groups.allSatisfy({ $0.allSatisfy { $0.isHexDigit } }) else { return nil }
        return upper
    }
}

/// One connected display as reported in the `displays` event: CGDirectDisplayID (Electron Display.id), its CGDisplay
/// UUID, NSScreen.localizedName and whether it carries the menu bar (the main display, NSScreen.screens.first).
public struct ScreenDescriptor: Equatable, Sendable {
    public var id: UInt32
    public var uuid: String
    public var name: String
    public var isMain: Bool

    public init(id: UInt32, uuid: String, name: String, isMain: Bool) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.isMain = isMain
    }
}

/// 第22条 M17: which display the island uses. Pure (the controller maps NSScreen.screens to descriptors), so the
/// follow-main / chosen / fallback / reconnect rules are unit-tested over fake screen lists.
public enum ScreenSelection {
    /// The display for `target` among `screens` (NSScreen.screens order): follow-main → the menu-bar display (the
    /// one marked `isMain`, else the first); a chosen display → that one when connected, else the menu-bar display.
    /// Stateless: a reconnect or a new main display is picked up by resolving again (screen-parameter changes).
    public static func resolve(_ target: IslandScreenTarget, screens: [ScreenDescriptor]) -> ScreenDescriptor? {
        let main = screens.first(where: \.isMain) ?? screens.first
        guard case let .display(uuid) = target else { return main }
        return screens.first { $0.uuid.caseInsensitiveCompare(uuid) == .orderedSame } ?? main
    }

    /// The CGDirectDisplayID of a chosen display that is connected; nil = the menu-bar display (跟随主屏, or the chosen
    /// one is unplugged). The helper maps nil straight to NSScreen.screens.first, so a menu-bar display missing from
    /// the list (no CGDisplay UUID) never sends the island to another display.
    public static func chosenConnectedId(_ target: IslandScreenTarget, screens: [ScreenDescriptor]) -> UInt32? {
        guard case let .display(uuid) = target else { return nil }
        return screens.first { $0.uuid.caseInsensitiveCompare(uuid) == .orderedSame }?.id
    }

    /// The `displays` event (helper → Electron): every connected display, menu-bar display first.
    public static func displaysEvent(_ screens: [ScreenDescriptor]) -> [String: Any] {
        ["event": displaysEventName,
         "displays": screens.map { ["id": Int($0.id), "uuid": $0.uuid, "name": $0.name, "main": $0.isMain] as [String: Any] }]
    }

    public static let displaysEventName = "displays"
}

/// `island.config`: `visible` is required, every other field is optional and
/// leaves the current value unchanged when absent.
public struct IslandConfig: Equatable, Sendable {
    public static let fontScaleRange: ClosedRange<Double> = 0.75 ... 2.0

    public var visible: Bool
    public var clickThrough: Bool?
    public var fontScale: Double?
    public var display: IslandDisplay?
    /// Which surface(s) `visible` applies to; nil keeps the current one (initially `.island`).
    public var surface: CaptionSurface?
    /// Bottom-subtitle settings; nil keeps the current ones.
    public var subtitles: SubtitleConfig?
    /// Language of the fixed labels; nil keeps the current one (initially 简体中文, also for older shells).
    public var locale: UILocale?
    /// #9 (capability `captionPreviewHold`): the settings page is on screen; show a sample on every surface
    /// the current `surface` shows, for as long as it stays true (replaces the one-shot 5 s preview).
    /// Strict JSON boolean; nil keeps the current value (initially false).
    public var previewHold: Bool?
    /// The selected extra languages for the bottom-subtitle sample during this hold.
    public var subtitlePreviewExtraCount: Int?
    /// D8 (capability `islandPin`): pinned = the island stays opened and on top; false closes it.
    /// Strict JSON boolean; nil keeps the current value (initially false).
    public var pinned: Bool?
    /// D7 (capability `islandWidth`): width preset of the island; nil keeps the current one (initially standard).
    public var width: IslandWidth?
    /// 第10条 (capability `captionsOff`): no floating captions anywhere (`surface` stays the position the user
    /// picked). Strict JSON boolean. Absent: false when the config carries `surface` (Electron always sends it,
    /// and an older shell never turns captions off), otherwise the current value is kept.
    public var captionsOff: Bool?
    /// N10 (capability `captionTapReturn`): the main window is minimized into the Dock (or hidden) during a live
    /// session; a tap on the closed island then sends `openMain` instead of opening it (D8 otherwise).
    /// Strict JSON boolean; nil keeps the current value (initially false).
    public var mainWindowAway: Bool?
    /// 第19条 (capability `islandAutoHide`): 自动隐藏（悬停显示）. The shown island stays invisible and click-through
    /// until the pointer rests on the notch / centre pill. Strict JSON boolean; nil keeps the current value
    /// (initially false). A shell that sends it also handles `islandAutoHideChanged` (the island menu offers the
    /// checkbox only then; otherwise it keeps 隐藏顶部悬浮窗).
    public var autoHide: Bool?
    /// 第22条 (capability `islandPlacement`): 顶部居中 / 左上 / 右上; nil keeps the current one (initially `top`).
    /// Lenient: an unknown value is ignored, never an error. A shell that sends it also handles
    /// `islandPlacementChanged` (the island menu offers 悬浮窗位置 only then).
    public var placement: IslandPlacement? = nil
    /// 第22条 M17 (capability `islandScreen`): 跟随主屏 (`"main"`) or a chosen display's CGDisplay UUID; nil keeps the
    /// current one (initially follow-main). Lenient: anything else is ignored, never an error.
    public var screen: IslandScreenTarget? = nil
    /// 第21条 (capability `meetingMini`): the meeting mini window while the main window is away during a live
    /// meeting, and its saved per-display placement. nil keeps the current one (initially disabled).
    public var meetingMini: MeetingMiniConfig? = nil
    /// 第29条 (capability `islandAppMenu`): the shell pops its app menu (the tray menu) on `showAppMenu`, so the
    /// opened island shows ⚙ next to 📌 and ⋯. Strict JSON boolean; nil keeps the current value (initially false).
    public var appMenu: Bool? = nil

    public init(visible: Bool, clickThrough: Bool? = nil, fontScale: Double? = nil, display: IslandDisplay? = nil,
                surface: CaptionSurface? = nil, subtitles: SubtitleConfig? = nil, locale: UILocale? = nil,
                previewHold: Bool? = nil, pinned: Bool? = nil, width: IslandWidth? = nil, captionsOff: Bool? = nil,
                mainWindowAway: Bool? = nil, autoHide: Bool? = nil, subtitlePreviewExtraCount: Int? = nil) {
        self.visible = visible
        self.autoHide = autoHide
        self.mainWindowAway = mainWindowAway
        self.captionsOff = captionsOff
        self.locale = locale
        self.previewHold = previewHold
        self.subtitlePreviewExtraCount = subtitlePreviewExtraCount.flatMap { (0..<CaptionTranslation.maxEntries).contains($0) ? $0 : nil }
        self.pinned = pinned
        self.width = width
        self.surface = surface
        self.subtitles = subtitles
        self.clickThrough = clickThrough
        self.fontScale = fontScale.map { min(Self.fontScaleRange.upperBound, max(Self.fontScaleRange.lowerBound, $0)) }
        self.display = display
    }

    public init(json dict: [String: Any]) throws {
        guard let visible = dict["visible"] as? Bool else {
            throw ControlParseError(code: "bad_command", message: "island.config needs boolean 'visible'")
        }
        var display: IslandDisplay?
        if let raw = dict["display"] as? String {
            guard let parsed = IslandDisplay(rawValue: raw) else {
                throw ControlParseError(code: "bad_command", message: "unknown display '\(raw)'")
            }
            display = parsed
        }
        var fontScale: Double?
        if let number = dict["fontScale"] as? NSNumber {
            guard number.doubleValue.isFinite, number.doubleValue > 0 else {
                throw ControlParseError(code: "bad_command", message: "fontScale must be a positive number")
            }
            fontScale = number.doubleValue
        }
        // Newer fields are lenient: an unknown surface or a malformed subtitles
        // object is ignored (the current value is kept), never an error.
        self.init(visible: visible, clickThrough: dict["clickThrough"] as? Bool, fontScale: fontScale, display: display,
                  surface: (dict["surface"] as? String).flatMap(CaptionSurface.init(rawValue:)),
                  subtitles: dict["subtitles"].flatMap(SubtitleConfig.init(json:)),
                  // Lenient: an unknown locale is ignored (the current labels stay).
                  locale: (dict["locale"] as? String).flatMap(UILocale.init(rawValue:)),
                  // Strict booleans / known presets only; anything else is ignored (never an error).
                  previewHold: parseBool(dict["previewHold"]),
                  pinned: parseBool(dict["pinned"]),
                  width: (dict["width"] as? String).flatMap(IslandWidth.init(rawValue:)),
                  captionsOff: parseBool(dict["captionsOff"]),
                  mainWindowAway: parseBool(dict["mainWindowAway"]),
                  autoHide: parseBool(dict["autoHide"]),
                  subtitlePreviewExtraCount: parseFiniteNumber(dict["subtitlePreviewExtraCount"]).flatMap(Int.init(exactly:)))
        // 第22条, lenient: an unknown placement is ignored (the current one is kept).
        placement = (dict["placement"] as? String).flatMap(IslandPlacement.init(rawValue:))
        // 第22条 M17, lenient: anything but "main" or a UUID is ignored (the current display is kept).
        screen = IslandScreenTarget(wire: dict["screen"])
        // Lenient: a malformed meetingMini is ignored (the current one is kept), never an error.
        meetingMini = dict["meetingMini"].flatMap(MeetingMiniConfig.init(json:))
        // 第29条, strict boolean; anything else is ignored.
        appMenu = parseBool(dict["appMenu"])
    }

    /// `captionsOff` as applied: the field, else false when the config carries a surface, else nil (keep).
    public var effectiveCaptionsOff: Bool? { captionsOff ?? (surface != nil ? false : nil) }
}

/// User actions on the island or the bottom subtitles, sent to Electron as
/// `{event:"island.action", action, …}`.
public enum IslandAction: Equatable, Sendable {
    case pause, resume, stop, toggleTts, openMain
    case setDisplay(IslandDisplay)
    /// ✕ on the subtitle bar. The helper has already hidden the subtitles itself: with the surface `subtitles`
    /// it turned the captions off (第10条, nothing shows), with `both` it switched to `.island`. Electron decides.
    case subtitlesClose
    /// End of a real drag; normalized anchor on that display.
    case subtitlesMoved(displayId: UInt32, x: Double, y: Double)
    /// Double-click on the drag handle (D9).
    case subtitlesPositionReset(displayId: UInt32, lastDisplayId: UInt32?)
    case subtitlesFontScaleChanged(Double)
    case subtitlesBackdropChanged(Bool)
    case subtitlesLockChanged(Bool)
    /// The hover bar's 对齐 button (左 → 中 → 右).
    case subtitlesAlignmentChanged(SubtitleAlignment)
    /// #10 (capability `subtitleOpacity`): the hover bar's ◐ (whole-subtitle opacity, 0.3…1.0).
    case subtitlesOpacityChanged(Double)
    /// #10 方案 7 (capability `subtitleMoveHint`): the one-time 「拖这里可以移动字幕」 hint was shown. Electron saves
    /// `subtitles.moveHintSeen` and stops sending `subtitles.moveHint: true`; never forwarded to the page.
    case subtitlesMoveHintSeen
    /// #6: island menu 隐藏顶部悬浮窗. Handled by Electron (hides the island for this session only).
    case hide
    /// #6: island menu 改用底部字幕. Handled by Electron (surface → `subtitles`).
    case useSubtitles
    /// D8 (capability `islandPin`): the pin button. The helper keeps the island opened and on top at once.
    case pin
    /// D8: un-pin; the helper closes the island at once.
    case unpin
    /// D7 (capability `islandWidth`): a width chosen on the island itself.
    case islandWidthChanged(IslandWidth)
    /// N10 (capability `captionTapReturn`): a plain click (no drag) on the bottom subtitles' text. Electron brings
    /// the meeting back only while the main window is minimized / hidden during a live session, else ignores it.
    case subtitlesClicked
    /// 第19条 (capability `islandAutoHide`): the island menu's 自动隐藏（悬停显示） checkbox. Electron saves it
    /// (turning it on also un-pins) and echoes `autoHide` / `pinned`.
    case islandAutoHideChanged(Bool)
    /// 第22条 (capability `islandPlacement`): a placement chosen in the island menu's 悬浮窗位置. Electron saves it and
    /// echoes `placement`; never forwarded to the page.
    case islandPlacementChanged(IslandPlacement)
    /// 第21条 (capability `meetingMini`): end of a real drag of the meeting mini window; the card's normalized
    /// origin on that display (MeetingMiniLayout). Electron saves it per display; never forwarded to the page.
    case meetingMiniMoved(displayId: UInt32, x: Double, y: Double)
    /// 第29条 (capability `islandAppMenu`): ⚙ on the opened island. x / y: the pointer in global screen points with a
    /// top-left origin on the primary display (Electron's screen coordinates); Electron pops its app menu there.
    case showAppMenu(x: Double, y: Double)

    public var name: String {
        switch self {
        case .pause: return "pause"
        case .resume: return "resume"
        case .stop: return "stop"
        case .toggleTts: return "toggleTts"
        case .openMain: return "openMain"
        case .setDisplay: return "setDisplay"
        case .subtitlesClose: return "subtitlesClose"
        case .subtitlesMoved: return "subtitlesMoved"
        case .subtitlesPositionReset: return "subtitlesPositionReset"
        case .subtitlesFontScaleChanged: return "subtitlesFontScaleChanged"
        case .subtitlesBackdropChanged: return "subtitlesBackdropChanged"
        case .subtitlesLockChanged: return "subtitlesLockChanged"
        case .subtitlesAlignmentChanged: return "subtitlesAlignmentChanged"
        case .subtitlesOpacityChanged: return "subtitlesOpacityChanged"
        case .subtitlesMoveHintSeen: return "subtitlesMoveHintSeen"
        case .hide: return "hide"
        case .useSubtitles: return "useSubtitles"
        case .pin: return "pin"
        case .unpin: return "unpin"
        case .islandWidthChanged: return "islandWidthChanged"
        case .subtitlesClicked: return "subtitlesClicked"
        case .islandAutoHideChanged: return "islandAutoHideChanged"
        case .islandPlacementChanged: return "islandPlacementChanged"
        case .meetingMiniMoved: return "meetingMiniMoved"
        case .showAppMenu: return "showAppMenu"
        }
    }

    public var event: [String: Any] {
        var object: [String: Any] = ["event": "island.action", "action": name]
        switch self {
        case let .setDisplay(display):
            object["display"] = display.rawValue
        case let .subtitlesMoved(displayId, x, y), let .meetingMiniMoved(displayId, x, y):
            object["displayId"] = NSNumber(value: displayId)
            object["x"] = x
            object["y"] = y
        case let .showAppMenu(x, y):
            object["x"] = x
            object["y"] = y
        case let .subtitlesPositionReset(displayId, lastDisplayId):
            object["displayId"] = NSNumber(value: displayId)
            object["lastDisplayId"] = lastDisplayId.map { NSNumber(value: $0) } ?? NSNull()
        case let .subtitlesFontScaleChanged(fontScale):
            object["fontScale"] = fontScale
        case let .subtitlesBackdropChanged(backdrop):
            object["backdrop"] = backdrop
        case let .subtitlesLockChanged(locked):
            object["locked"] = locked
        case let .subtitlesAlignmentChanged(alignment):
            object["alignment"] = alignment.rawValue
        case let .subtitlesOpacityChanged(opacity):
            object["opacity"] = opacity
        case let .islandWidthChanged(width):
            object["width"] = width.rawValue
        case let .islandAutoHideChanged(autoHide):
            object["autoHide"] = autoHide
        case let .islandPlacementChanged(placement):
            object["placement"] = placement.rawValue
        case .pause, .resume, .stop, .toggleTts, .openMain, .subtitlesClose, .subtitlesMoveHintSeen, .hide, .useSubtitles, .pin, .unpin,
             .subtitlesClicked:
            break
        }
        return object
    }

    public init?(event: [String: Any]) {
        guard event["event"] as? String == "island.action", let action = event["action"] as? String else { return nil }
        switch action {
        case "pause": self = .pause
        case "resume": self = .resume
        case "stop": self = .stop
        case "toggleTts": self = .toggleTts
        case "openMain": self = .openMain
        case "setDisplay":
            guard let display = (event["display"] as? String).flatMap(IslandDisplay.init(rawValue:)) else { return nil }
            self = .setDisplay(display)
        case "subtitlesClose": self = .subtitlesClose
        case "subtitlesMoved":
            guard let displayId = parseDisplayId(event["displayId"]),
                  let x = parseFiniteNumber(event["x"]), let y = parseFiniteNumber(event["y"]) else { return nil }
            self = .subtitlesMoved(displayId: displayId, x: min(1, max(0, x)), y: min(1, max(0, y)))
        case "subtitlesPositionReset":
            guard let displayId = parseDisplayId(event["displayId"]), let raw = event["lastDisplayId"] else { return nil }
            if raw is NSNull {
                self = .subtitlesPositionReset(displayId: displayId, lastDisplayId: nil)
            } else {
                guard let last = parseDisplayId(raw) else { return nil }
                self = .subtitlesPositionReset(displayId: displayId, lastDisplayId: last)
            }
        case "subtitlesFontScaleChanged":
            guard let fontScale = parseFiniteNumber(event["fontScale"]), fontScale > 0 else { return nil }
            self = .subtitlesFontScaleChanged(SubtitleConfig.clampFontScale(fontScale))
        case "subtitlesBackdropChanged":
            guard let backdrop = parseBool(event["backdrop"]) else { return nil }
            self = .subtitlesBackdropChanged(backdrop)
        case "subtitlesLockChanged":
            guard let locked = parseBool(event["locked"]) else { return nil }
            self = .subtitlesLockChanged(locked)
        case "subtitlesAlignmentChanged":
            guard let alignment = (event["alignment"] as? String).flatMap(SubtitleAlignment.init(rawValue:)) else { return nil }
            self = .subtitlesAlignmentChanged(alignment)
        case "subtitlesOpacityChanged":
            guard let opacity = parseFiniteNumber(event["opacity"]) else { return nil }
            self = .subtitlesOpacityChanged(SubtitleConfig.clampOpacity(opacity))
        case "subtitlesMoveHintSeen": self = .subtitlesMoveHintSeen
        case "hide": self = .hide
        case "useSubtitles": self = .useSubtitles
        case "pin": self = .pin
        case "unpin": self = .unpin
        case "islandWidthChanged":
            guard let width = (event["width"] as? String).flatMap(IslandWidth.init(rawValue:)) else { return nil }
            self = .islandWidthChanged(width)
        case "subtitlesClicked": self = .subtitlesClicked
        case "meetingMiniMoved":
            guard let displayId = parseDisplayId(event["displayId"]),
                  let x = parseFiniteNumber(event["x"]), let y = parseFiniteNumber(event["y"]) else { return nil }
            self = .meetingMiniMoved(displayId: displayId, x: min(1, max(0, x)), y: min(1, max(0, y)))
        case "showAppMenu":
            guard let x = parseFiniteNumber(event["x"]), let y = parseFiniteNumber(event["y"]) else { return nil }
            self = .showAppMenu(x: x, y: y)
        case "islandAutoHideChanged":
            guard let autoHide = parseBool(event["autoHide"]) else { return nil }
            self = .islandAutoHideChanged(autoHide)
        case "islandPlacementChanged":
            guard let placement = (event["placement"] as? String).flatMap(IslandPlacement.init(rawValue:)) else { return nil }
            self = .islandPlacementChanged(placement)
        default: return nil
        }
    }
}

extension IslandAction {
    /// Actions Electron handles itself (window / preference changes) and never forwards to the page.
    public var isShellLocal: Bool {
        switch self {
        case .hide, .useSubtitles, .pin, .unpin, .islandWidthChanged, .subtitlesClicked, .islandAutoHideChanged,
             .meetingMiniMoved, .islandPlacementChanged: return true
        default: return false
        }
    }
}

// MARK: - presentation (pure, shared by the SwiftUI views and tests)

public enum CaptionRole: Equatable, Sendable {
    /// Main line (white).
    case primary
    /// Companion line (grey, smaller): the source text in bilingual mode.
    case secondary
    /// Placeholder while a translation is pending.
    case pending
}

public struct CaptionLine: Equatable, Sendable {
    public var text: String
    public var role: CaptionRole
    public var done: Bool
    /// 多语言字幕: the language tag drawn before the line (several languages shown); nil otherwise.
    public var label: String?
    /// 多语言字幕: an extra (non-primary) language's line (smaller than the primary translation).
    public var extra: Bool

    public init(text: String, role: CaptionRole, done: Bool, label: String? = nil, extra: Bool = false) {
        self.text = text
        self.role = role
        self.done = done
        self.label = label
        self.extra = extra
    }
}

public enum CaptionPresentation {
    public static let translationPending = "翻译中…"
    public static let listening = "正在聆听…"
    public static let emptyHint = "开始同传后，字幕会显示在这里"
    /// #9: the island's sample line while the settings page holds a preview.
    public static let islandPreviewLabel = "顶部字幕会显示在这里"

    public static func islandPreviewLine(_ locale: UILocale = .zhHans) -> CaptionLine {
        CaptionLine(text: Strings.text(islandPreviewLabel, locale), role: .primary, done: true)
    }

    /// 第20条: the island sample follows 字幕显示 like the bottom sample (SubtitleContent.previewSample):
    /// 双语 → the sample source above 「顶部字幕会显示在这里」; 原文 → the source sample alone; 译文 → the label alone.
    public static func islandPreviewLines(display: IslandDisplay, locale: UILocale = .zhHans) -> [CaptionLine] {
        islandPreviewLines(display: display, locale: locale, extraLanguages: 0)
    }

    /// 多语言字幕: with extra languages (the last snapshot's count) the sample stacks that many sample extra lines.
    public static func islandPreviewLines(display: IslandDisplay, locale: UILocale, extraLanguages: Int) -> [CaptionLine] {
        let source = CaptionLine(text: SubtitleContent.previewSourceSample, role: .primary, done: true)
        let extras = SubtitleContent.previewExtraSamples.prefix(max(0, extraLanguages))
            .map { CaptionLine(text: $0.text, role: .primary, done: true, label: $0.label, extra: true) }
        switch display {
        case .source: return [source]
        case .translation: return [islandPreviewLine(locale)] + extras
        case .bilingual: return [CaptionLine(text: source.text, role: .secondary, done: true), islandPreviewLine(locale)] + extras
        }
    }

    /// 多语言字幕: height (pt at font scale 1) of a closed-strip line: 原文 15, an extra language 17, the primary 19.
    public static func stripLineHeight(_ line: CaptionLine, equalTranslationSize: Bool = false) -> CGFloat {
        if line.extra && !equalTranslationSize { return 17 }
        return line.role == .secondary ? 15 : 19
    }

    /// Base font sizes shared by the strip and card. Pending translations use the primary size in equal-size mode.
    public static func translationFontSize(expanded: Bool, extra: Bool, pending: Bool, equal: Bool) -> CGFloat {
        let primary: CGFloat = expanded ? 14 : 13.5
        if equal { return primary }
        if pending { return !expanded && extra ? 11 : 12 }
        return extra ? (expanded ? 13 : 12) : primary
    }

    /// Height (pt at font scale 1) of the most lines the closed strip can show: 原文 + primary + each extra language.
    public static func stripMaxLinesHeight(extraLanguages: Int, equalTranslationSize: Bool = false) -> CGFloat {
        15 + 19 + (equalTranslationSize ? 19 : 17) * CGFloat(max(0, min(CaptionTranslation.maxEntries - 1, extraLanguages)))
    }

    /// 多语言字幕: the extra languages' lines of a row (翻译中… while one is still coming; nothing once it ended empty).
    static func extraLines(_ row: CaptionRow, locale: UILocale) -> [CaptionLine] {
        row.extraTranslations.compactMap { entry in
            let text = clean(entry.text)
            if !text.isEmpty { return CaptionLine(text: text, role: .primary, done: entry.done, label: entry.label, extra: true) }
            if entry.done { return nil }
            return CaptionLine(text: translationPending(locale), role: .pending, done: false, label: entry.label, extra: true)
        }
    }

    public static func translationPending(_ locale: UILocale) -> String { Strings.text(translationPending, locale) }
    public static func listening(_ locale: UILocale) -> String { Strings.text(listening, locale) }
    public static func emptyHint(_ locale: UILocale) -> String { Strings.text(emptyHint, locale) }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Closed-island strip: the newest text for the display mode. One line for
    /// `source` / `translation`; `bilingual` adds the source above the
    /// translation of the same (newest) row.
    /// `holdSince`: the bilingual hold of the bottom subtitles (第8条, BilingualHold); nil = the newest row at once.
    /// 第20条: in `bilingual` a picked row with a source and no translation yet adds a `.pending`
    /// 「翻译中…」 line, so 原文+译文 keeps two lines (a finished row that never got one stays single).
    public static func stripLines(rows: [CaptionRow], display: IslandDisplay, now: Date = Date(),
                                  holdSince: [String: Date]? = nil, hold: TimeInterval = BilingualHold.defaultHold,
                                  locale: UILocale = .zhHans) -> [CaptionLine] {
        switch display {
        case .source:
            guard let row = rows.last(where: { !clean($0.source).isEmpty }) else { return [] }
            return [CaptionLine(text: clean(row.source), role: .primary, done: row.sourceDone)]
        case .translation:
            guard let row = rows.last(where: { !clean($0.translation).isEmpty }) else { return [] }
            return [CaptionLine(text: clean(row.translation), role: .primary, done: row.translationDone, label: row.primaryLabel)]
                + extraLines(row, locale: locale)
        case .bilingual:
            let picked: CaptionRow?
            if let holdSince {
                picked = BilingualHold.pick(rows: rows, now: now, sourceOnlySince: holdSince, hold: hold).map { rows[$0.index] }
            } else {
                picked = rows.last(where: { !clean($0.source).isEmpty || !clean($0.translation).isEmpty })
            }
            guard let row = picked else { return [] }
            var lines: [CaptionLine] = []
            if !clean(row.source).isEmpty {
                lines.append(CaptionLine(text: clean(row.source), role: .secondary, done: row.sourceDone))
            }
            if !clean(row.translation).isEmpty {
                lines.append(CaptionLine(text: clean(row.translation), role: .primary, done: row.translationDone, label: row.primaryLabel))
            } else if !lines.isEmpty, !row.translationDone {
                lines.append(CaptionLine(text: translationPending(locale), role: .pending, done: false, label: row.primaryLabel))
            }
            // 多语言字幕: the other languages of the same sentence under the primary (原文 → 主要 → 其他).
            if !lines.isEmpty { lines += extraLines(row, locale: locale) }
            return lines
        }
    }

    /// Lines of one caption card (opened panel), top to bottom.
    public static func cardLines(_ row: CaptionRow, display: IslandDisplay, locale: UILocale = .zhHans) -> [CaptionLine] {
        let source = clean(row.source)
        let translation = clean(row.translation)
        let translated: CaptionLine = translation.isEmpty
            ? CaptionLine(text: row.translationDone ? "" : translationPending(locale), role: .pending, done: row.translationDone,
                          label: row.primaryLabel)
            : CaptionLine(text: translation, role: .primary, done: row.translationDone, label: row.primaryLabel)
        switch display {
        case .source:
            return [CaptionLine(text: source, role: .primary, done: row.sourceDone)]
        case .translation:
            return (translated.text.isEmpty ? [] : [translated]) + extraLines(row, locale: locale)
        case .bilingual:
            var lines = [CaptionLine(text: source, role: .secondary, done: row.sourceDone)]
            if !translated.text.isEmpty { lines.append(translated) }
            return lines + extraLines(row, locale: locale)
        }
    }

    /// "mm:ss", or "h:mm:ss" from one hour on.
    public static func formatElapsed(ms: Int) -> String {
        let total = max(0, ms) / 1000
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// The snapshot's `elapsedMs` advanced locally while recording, so the
    /// timer ticks between updates; frozen in every other state.
    public static func liveElapsedMs(snapshotMs: Int, receivedAt: Date, now: Date, status: IslandStatus) -> Int {
        guard status == .recording else { return max(0, snapshotMs) }
        return max(0, snapshotMs) + max(0, Int(now.timeIntervalSince(receivedAt) * 1000))
    }

    /// Same, for a whole snapshot: a meeting's timer also runs while my microphone is closed.
    public static func liveElapsedMs(_ snapshot: CaptionSnapshot, receivedAt: Date, now: Date) -> Int {
        liveElapsedMs(snapshotMs: snapshot.elapsedMs, receivedAt: receivedAt, now: now,
                      status: snapshot.meetingLive ? .recording : snapshot.status)
    }

    /// Status text of the opened island: 会议中 for a live meeting (the capsule shows the microphone).
    public static func statusLabel(_ snapshot: CaptionSnapshot, locale: UILocale = .zhHans) -> String {
        Strings.text(snapshot.meetingLive ? "会议中" : statusLabel(snapshot.status), locale)
    }

    public static func statusLabel(_ status: IslandStatus, locale: UILocale) -> String {
        Strings.text(statusLabel(status), locale)
    }

    public static func statusLabel(_ status: IslandStatus) -> String {
        switch status {
        case .idle: return "未开始"
        case .connecting: return "连接中"
        case .recording: return "同传中"
        case .paused: return "已暂停"
        case .processing: return "处理中"
        case .finished: return "已结束"
        case .error: return "出错了"
        }
    }

    public static func displayLabel(_ display: IslandDisplay, locale: UILocale) -> String {
        Strings.text(displayLabel(display), locale)
    }

    public static func displayLabel(_ display: IslandDisplay) -> String {
        switch display {
        case .source: return "原文"
        case .translation: return "译文"
        case .bilingual: return "双语"
        }
    }
}

public enum IslandMetrics {
    /// Extra width of the opened island for control labels longer than the Chinese ones
    /// (the meeting row: 关麦 · 离开会议 · 原文/译文/双语 · 返回会议 · pin · ⋯). Only English needs it; the
    /// others keep the original 580 pt; LunaAudioHelperTests measures the control rows per locale.
    public static func openedExtraWidth(_ locale: UILocale) -> CGFloat {
        switch locale {
        case .zhHans, .zhHant, .ja, .ko: return 0
        case .en: return 130
        }
    }

    /// Extra width on EACH side of the notch for the closed island (notched Macs; 112 pt per side
    /// in Chinese). The trailing microphone capsule (已开麦 → Microphone on …) is longer in the other
    /// languages and would otherwise slide under the camera; LunaAudioHelperTests measures it.
    public static func closedExtraSideWidth(_ locale: UILocale) -> CGFloat {
        switch locale {
        case .zhHans, .zhHant: return 0
        case .ja, .ko: return 40
        case .en: return 52
        }
    }

    /// D7 `narrow` on a notched Mac: the smallest side (each side of the notch, padding included) that
    /// still fits the timer (up to h:mm:ss) on the left and 原文/译文/双语 + 译音 on the right. A meeting
    /// (microphone capsule) keeps the standard width. LunaAudioHelperTests measures it per locale.
    public static func closedMinSideWidth(_ locale: UILocale) -> CGFloat {
        92 + closedExtraSideWidth(locale) / 2
    }

    /// D7 `narrow` without a notch (top-centre pill; standard 340 pt).
    public static let closedMinPillWidth: CGFloat = 272

    // MARK: 第19条 窄 (capability islandAutoHide)

    /// Horizontal padding of the closed island under 窄 (standard: closedTopRadius + 12 = 22 pt).
    public static let compactClosedPadding: CGFloat = 14
    /// Under 窄 the closed header is compact (an icon instead of 原文/译文/双语, an icon-only microphone capsule): each
    /// side of the notch needs the timer (up to h:mm:ss) or the two icons, plus padding and half the 8 pt gap.
    /// LunaAudioHelperTests measures the content per locale.
    public static let compactClosedContentSide: CGFloat = 62
    public static var compactClosedSideWidth: CGFloat { compactClosedPadding + 4 + compactClosedContentSide }

    /// 窄 on a notched Mac: the narrowest closed island the compact header fits (the notch plus both sides).
    public static func compactClosedWidth(notchWidth: CGFloat) -> CGFloat {
        notchWidth + 2 * compactClosedSideWidth
    }

    /// The narrowest opened island whose 窄 control row (icons only, 确认结束 in words) and opened header fit, per
    /// locale: 窄 opens at max(this, 0.8 × standard). LunaAudioHelperTests measures the rows per locale
    /// (2026-11-18: zh 415, ja 435, ko 429, en 519 pt of controls + 46 pt padding).
    public static func openedMinWidth(_ locale: UILocale) -> CGFloat {
        switch locale {
        case .zhHans, .zhHant: return 464
        case .ja, .ko: return 484
        case .en: return 568
        }
    }

    // MARK: screen-size adaptation

    /// Screens at least this wide grow the notch-less pill (a 1920 menu bar can be full of app menus).
    public static let pillGrowthMinScreenWidth: CGFloat = 2240

    /// Standard width of the closed island: notched = the notch plus 112 pt (+ locale extra) per side;
    /// notch-less pill = 340 pt, or 18 % of a ≥ 2240 pt wide screen, at most 460 pt.
    public static func closedBaseWidth(screenWidth: CGFloat, hasNotch: Bool, notchWidth: CGFloat, locale: UILocale) -> CGFloat {
        if hasNotch { return notchWidth + 2 * (112 + closedExtraSideWidth(locale)) }
        guard screenWidth >= pillGrowthMinScreenWidth else { return 340 }
        return min(460, max(340, (0.18 * screenWidth).rounded()))
    }

    /// Height of the opened island's caption list at fontScale ≤ 1: 36 % of the screen height, 330…520 pt
    /// (330 up to 916 pt high, about 400 on 16-inch, 518 on 1440 pt high screens); × min(fontScale, 1.5) with
    /// fontScale below 1 counted as 1 (as before: IslandViewModel.openedSize has always used max(1, fontScale)).
    public static func openedListHeight(screenHeight: CGFloat, fontScale: CGFloat) -> CGFloat {
        min(520, max(330, 0.36 * screenHeight)) * min(max(1, fontScale), 1.5)
    }

    /// Opened island height: header + control row + list + bottom padding, at most 75 % of the screen.
    public static func openedHeight(screenHeight: CGFloat, headerHeight: CGFloat, fontScale: CGFloat) -> CGFloat {
        min(screenHeight * 0.75, headerHeight + 52 + openedListHeight(screenHeight: screenHeight, fontScale: fontScale) + 14)
    }

    /// Height of the (full-width, transparent) island panel: 820 pt, or more when the opened island needs it;
    /// never more than the screen. `topOffset` (第22条): how far below the screen top the island starts (a corner
    /// card sits menu bar + 6 pt down), so a tall opened corner island is not clipped.
    public static func panelHeight(screenHeight: CGFloat, openedHeight: CGFloat, topOffset: CGFloat = 0) -> CGFloat {
        min(screenHeight, max(820, openedHeight + max(0, topOffset) + 40))
    }
}
