import CoreFoundation
import CoreGraphics
import Foundation

// Bottom subtitles (PROTOCOL.md § Bottom subtitles): film-style captions near
// the bottom of the screen, shown instead of / next to the top island. This
// file is pure (no AppKit): wire models, content selection, fade timing, tail
// fitting and window geometry, all unit tested.

// MARK: - strict JSON parsing

private func isCFBoolean(_ value: Any) -> Bool {
    CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
}

/// true/false only when the value is a CFBoolean (JSON true/false); NSNumber 0/1 → nil.
public func parseBool(_ value: Any?) -> Bool? {
    guard let value, let number = value as? NSNumber, isCFBoolean(number) else { return nil }
    return number.boolValue
}

/// Finite Double from a non-Bool NSNumber; Bool, NaN, ±Inf, strings → nil.
public func parseFiniteNumber(_ value: Any?) -> Double? {
    guard let value, let number = value as? NSNumber, !isCFBoolean(number) else { return nil }
    let double = number.doubleValue
    return double.isFinite ? double : nil
}

/// Integral non-Bool NSNumber in 0…UInt32.max; negatives, fractions, > UInt32.max, Bool, strings → nil.
public func parseDisplayId(_ value: Any?) -> UInt32? {
    guard let double = parseFiniteNumber(value), double >= 0, double <= Double(UInt32.max),
          double == double.rounded(.towardZero) else { return nil }
    return UInt32(double)
}

private func clamp01(_ value: Double) -> Double { min(1, max(0, value.isFinite ? value : 0)) }

// MARK: - wire models

/// Where live captions are shown: the top island, the bottom subtitles, or both.
public enum CaptionSurface: String, Equatable, Sendable, CaseIterable {
    case island, subtitles, both
    public var showsIsland: Bool { self != .subtitles }
    public var showsSubtitles: Bool { self != .island }
}

/// Normalized subtitle anchor (bottom-centre of the text plate) within a
/// display's visibleFrame: 0…1 on both axes, origin bottom-left.
public struct SubtitlePosition: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = clamp01(x)
        self.y = clamp01(y)
    }

    /// Screen-size adaptation: x = 0 / 1 is the 屏幕左下 / 屏幕右下 preset (or a drag clamped against that
    /// edge, SubtitleLayout.persistedPosition): the column is pinned to that edge of the visible frame.
    public var edgePin: SubtitleEdge? {
        if x <= 0 { return .left }
        if x >= 1 { return .right }
        return nil
    }
}

/// The visible-frame side a corner-preset column is pinned to.
public enum SubtitleEdge: String, Equatable, Sendable {
    case left, right

    /// The alignment drawn for a centred subtitle pinned to this edge (the text hugs the corner).
    public var alignment: SubtitleAlignment { self == .left ? .left : .right }
}

/// Per-display saved positions + the display the subtitles were last dragged to.
public struct SubtitlePlacement: Equatable, Sendable {
    public static let maxPositions = 16

    public var lastDisplayId: UInt32?
    public var positions: [UInt32: SubtitlePosition]

    public init(lastDisplayId: UInt32? = nil, positions: [UInt32: SubtitlePosition] = [:]) {
        self.lastDisplayId = lastDisplayId
        self.positions = positions
    }

    /// Lenient: bad entries are skipped, x/y clamped, a later duplicate wins,
    /// and only the last 16 entries (array order) are kept.
    public init(json: Any) {
        let dict = json as? [String: Any] ?? [:]
        var ordered: [(UInt32, SubtitlePosition)] = []
        for entry in dict["positions"] as? [Any] ?? [] {
            guard let item = entry as? [String: Any],
                  let id = parseDisplayId(item["displayId"]),
                  let x = parseFiniteNumber(item["x"]),
                  let y = parseFiniteNumber(item["y"]) else { continue }
            ordered.removeAll { $0.0 == id }
            ordered.append((id, SubtitlePosition(x: x, y: y)))
        }
        var positions: [UInt32: SubtitlePosition] = [:]
        for (id, position) in ordered.suffix(Self.maxPositions) { positions[id] = position }
        self.init(lastDisplayId: parseDisplayId(dict["lastDisplayId"]), positions: positions)
    }

    /// A drag ended on `displayId`: remember the position and that display.
    public mutating func record(displayId: UInt32, _ position: SubtitlePosition) {
        positions[displayId] = position
        lastDisplayId = displayId
        while positions.count > Self.maxPositions,
              let drop = positions.keys.filter({ $0 != displayId }).min() {
            positions.removeValue(forKey: drop)
        }
    }

    /// D9: removes displayId's position; lastDisplayId = keepDisplay ? displayId : nil.
    public mutating func reset(displayId: UInt32, keepDisplay: Bool) {
        positions.removeValue(forKey: displayId)
        lastDisplayId = keepDisplay ? displayId : nil
    }
}

/// Text alignment inside the subtitle column. The column itself stays centred
/// on the dragged anchor (positions need no migration); only the text moves.
public enum SubtitleAlignment: String, Equatable, Sendable, CaseIterable {
    case left, center, right

    /// Hover-bar cycle: 左 → 中 → 右 → 左.
    public var next: SubtitleAlignment {
        switch self {
        case .left: return .center
        case .center: return .right
        case .right: return .left
        }
    }

    /// The drawn alignment: 居中 in a column pinned to an edge hugs that edge; 左 / 右 picked by the user win.
    public func effective(edgePinned: SubtitleEdge?) -> SubtitleAlignment {
        guard self == .center, let edgePinned else { return self }
        return edgePinned.alignment
    }

    /// The 对齐 button's next value: `next` normally; pinned to an edge (where 居中 looks like that edge)
    /// it toggles 左 ↔ 右 from the drawn alignment, so every click visibly changes the text.
    public func next(edgePinned: SubtitleEdge?) -> SubtitleAlignment {
        guard edgePinned != nil else { return next }
        return effective(edgePinned: edgePinned) == .left ? .right : .left
    }

    public var label: String {
        switch self {
        case .left: return "左对齐"
        case .center: return "居中"
        case .right: return "右对齐"
        }
    }

    public func label(_ locale: UILocale) -> String { Strings.text(label, locale) }
}

/// Column width preset (fraction of the screen width; `standard` is the old fixed 60 %).
public enum SubtitleWidth: String, Equatable, Sendable, CaseIterable {
    case narrow, standard, wide

    public var fraction: CGFloat {
        switch self {
        case .narrow: return 0.45
        case .standard: return 0.60
        case .wide: return 0.80
        }
    }

    /// Screen-size adaptation: the column is also capped at this many ems of the primary font size, so a
    /// line keeps about the same number of characters on 2560 / 3440 wide screens (it scales with A±).
    public var emCap: CGFloat {
        switch self {
        case .narrow: return 24
        case .standard: return 32
        case .wide: return 44
        }
    }

    /// emCap of the preset with this fraction (a fraction that is no preset: 32 em per 60 %).
    public static func emCap(fraction: CGFloat) -> CGFloat {
        if let preset = allCases.first(where: { abs($0.fraction - fraction) < 0.001 }) { return preset.emCap }
        return fraction * SubtitleWidth.standard.emCap / SubtitleWidth.standard.fraction
    }
}

public enum SubtitleTextColor: Equatable, Sendable {
    case automatic
    case rgb(red: UInt8, green: UInt8, blue: UInt8)

    init?(wire: Any?) {
        guard let wire = wire as? String else { return nil }
        if wire == "auto" {
            self = .automatic
            return
        }
        let hex = wire.utf8.dropFirst()
        let digits = UInt8(ascii: "0")...UInt8(ascii: "9")
        let letters = UInt8(ascii: "A")...UInt8(ascii: "F")
        guard wire.utf8.first == UInt8(ascii: "#"), hex.count == 6,
              hex.allSatisfy({ digits.contains($0) || letters.contains($0) }),
              let value = UInt32(wire.dropFirst(), radix: 16) else { return nil }
        self = .rgb(red: UInt8(truncatingIfNeeded: value >> 16),
                    green: UInt8(truncatingIfNeeded: value >> 8),
                    blue: UInt8(truncatingIfNeeded: value))
    }
}

/// `island.config.subtitles`: every field optional (absent / invalid keeps the
/// current value). `preview` is a one-shot request (D16).
public struct SubtitleConfig: Equatable, Sendable {
    public static let fontScaleRange: ClosedRange<Double> = 0.8 ... 1.6
    public static let fontScaleStep = 0.1
    public static let lineScaleRange: ClosedRange<Double> = 0.6 ... 2.0
    public static let defaultLineScale = 1.0
    public static let maxLinesRange: ClosedRange<Int> = 1 ... 3
    public static let defaultMaxLines = 2
    public static let extraMaxLinesRange: ClosedRange<Int> = 1 ... 2
    public static let defaultExtraMaxLines = 1
    public static let backdropOpacityRange: ClosedRange<Double> = 0.2 ... 0.85
    public static let defaultBackdropOpacity = 0.45
    /// #10 (capability `subtitleOpacity`): opacity of the whole subtitle (text, outline, plate, 已暂停 pill),
    /// never of the hover bar or the lock toast.
    public static let opacityRange: ClosedRange<Double> = 0.3 ... 1.0
    public static let defaultOpacity = 1.0

    public var backdrop: Bool?
    public var locked: Bool?
    public var fontScale: Double?
    /// Style (capability `subtitleStyle`).
    public var alignment: SubtitleAlignment?
    public var maxLines: Int?
    public var secondTranslationMaxLines: Int?
    public var thirdTranslationMaxLines: Int?
    public var textColor: SubtitleTextColor?
    public var width: SubtitleWidth?
    public var backdropOpacity: Double?
    /// Whole-subtitle opacity 0.3…1.0 (capability `subtitleOpacity`); nil keeps the current value.
    public var opacity: Double?
    /// #10 方案 7 (capability `subtitleMoveHint`): true = the one-time 「拖这里可以移动字幕」 hint has not been seen yet
    /// (Electron `subtitles.moveHintSeen`), so the helper may show it once; false / absent = never show it.
    public var moveHint: Bool?
    /// N5 (capability `bilingualHold`): seconds the previous translation stays up in bilingual mode before a
    /// newer source-only sentence takes over (BilingualHold, clamped 0.5…8, default 2.5); nil keeps the current one.
    public var bilingualHold: Double?
    public var preferredDisplayId: UInt32?
    public var preview: Bool
    public var placement: SubtitlePlacement?
    /// Mac 多屏字幕 (capability `subtitleScreens`): the displays that each show a copy of the bottom subtitles
    /// (`"all"` or CGDisplay UUIDs); nil keeps the current choice. A helper that never got one shows a single copy
    /// placed as before (lastDisplayId → preferredDisplayId → main).
    public var screens: SubtitleScreens?
    public var equalTranslationSize: Bool?
    public var sourceScale: Double?
    public var primaryScale: Double?
    public var extraScale: Double?
    public var sameSize: Bool?
    public var backdropSizing: SubtitleBackdropSizing?
    public var screenOverrides: [String: SubtitleScreenOverride]?
    public var fullscreenExit: FullscreenCaptionExit?

    public init(backdrop: Bool? = nil, locked: Bool? = nil, fontScale: Double? = nil,
                alignment: SubtitleAlignment? = nil, maxLines: Int? = nil, width: SubtitleWidth? = nil,
                backdropOpacity: Double? = nil,
                preferredDisplayId: UInt32? = nil, preview: Bool = false, placement: SubtitlePlacement? = nil,
                opacity: Double? = nil, moveHint: Bool? = nil, bilingualHold: Double? = nil,
                screens: SubtitleScreens? = nil, equalTranslationSize: Bool? = nil,
                backdropSizing: SubtitleBackdropSizing? = nil, screenOverrides: [String: SubtitleScreenOverride]? = nil,
                fullscreenExit: FullscreenCaptionExit? = nil,
                sourceScale: Double? = nil, primaryScale: Double? = nil, extraScale: Double? = nil, sameSize: Bool? = nil,
                secondTranslationMaxLines: Int? = nil, thirdTranslationMaxLines: Int? = nil,
                textColor: SubtitleTextColor? = nil) {
        self.backdrop = backdrop
        self.locked = locked
        self.fontScale = fontScale.map(Self.clampFontScale)
        self.alignment = alignment
        self.maxLines = maxLines.flatMap { Self.maxLinesRange.contains($0) ? $0 : nil }
        self.secondTranslationMaxLines = secondTranslationMaxLines.flatMap { Self.extraMaxLinesRange.contains($0) ? $0 : nil }
        self.thirdTranslationMaxLines = thirdTranslationMaxLines.flatMap { Self.extraMaxLinesRange.contains($0) ? $0 : nil }
        self.textColor = textColor
        self.width = width
        self.backdropOpacity = backdropOpacity.map(Self.clampBackdropOpacity)
        self.opacity = opacity.map(Self.clampOpacity)
        self.moveHint = moveHint
        self.bilingualHold = bilingualHold.map(BilingualHold.clampHold)
        self.preferredDisplayId = preferredDisplayId
        self.preview = preview
        self.placement = placement
        self.screens = screens
        self.equalTranslationSize = equalTranslationSize
        self.sourceScale = sourceScale.map(Self.clampLineScale)
        self.primaryScale = primaryScale.map(Self.clampLineScale)
        self.extraScale = extraScale.map(Self.clampLineScale)
        self.sameSize = sameSize
        self.backdropSizing = backdropSizing
        self.screenOverrides = screenOverrides
        self.fullscreenExit = fullscreenExit
    }

    /// nil when not an object.
    public init?(json: Any) {
        guard let dict = json as? [String: Any] else { return nil }
        var fontScale: Double?
        if let number = parseFiniteNumber(dict["fontScale"]), number > 0 { fontScale = number }
        // maxLines: an integral 1…3 only (2.5, 0, 4, true → ignored, like the shell).
        var maxLines: Int?
        if let number = parseFiniteNumber(dict["maxLines"]), number == number.rounded(.towardZero),
           Self.maxLinesRange.contains(Int(number)) { maxLines = Int(number) }
        self.init(
            backdrop: parseBool(dict["backdrop"]),
            locked: parseBool(dict["locked"]),
            fontScale: fontScale,
            alignment: (dict["alignment"] as? String).flatMap(SubtitleAlignment.init(rawValue:)),
            maxLines: maxLines,
            width: (dict["width"] as? String).flatMap(SubtitleWidth.init(rawValue:)),
            backdropOpacity: parseFiniteNumber(dict["backdropOpacity"]),
            preferredDisplayId: parseDisplayId(dict["preferredDisplayId"]),
            preview: parseBool(dict["preview"]) == true,
            placement: (dict["placement"] as? [String: Any]).map(SubtitlePlacement.init(json:)),
            // A finite number, clamped to 0.3…1.0; anything else is ignored.
            opacity: parseFiniteNumber(dict["opacity"]),
            // A strict boolean only.
            moveHint: parseBool(dict["moveHint"]),
            // A positive finite number of seconds, clamped to 0.5…8; anything else is ignored.
            bilingualHold: parseFiniteNumber(dict["bilingualHold"]).flatMap { $0 > 0 ? $0 : nil },
            // `"all"` or a non-empty list of display UUIDs; anything else is ignored (the current choice is kept).
            screens: SubtitleScreens(wire: dict["screens"]),
            equalTranslationSize: parseBool(dict["equalTranslationSize"]),
            backdropSizing: (dict["backdropSizing"] as? String).flatMap(SubtitleBackdropSizing.init(rawValue:)),
            screenOverrides: (dict["screenOverrides"] as? [String: Any]).map(SubtitleScreenOverride.parse),
            fullscreenExit: (dict["fullscreenExit"] as? [String: Any]).flatMap(FullscreenCaptionExit.init(json:)),
            sourceScale: parseFiniteNumber(dict["sourceScale"]),
            primaryScale: parseFiniteNumber(dict["primaryScale"]),
            extraScale: parseFiniteNumber(dict["extraScale"]),
            sameSize: parseBool(dict["sameSize"]),
            secondTranslationMaxLines: parseFiniteNumber(dict["secondTranslationMaxLines"]).flatMap(Int.init(exactly:)),
            thirdTranslationMaxLines: parseFiniteNumber(dict["thirdTranslationMaxLines"]).flatMap(Int.init(exactly:)),
            textColor: SubtitleTextColor(wire: dict["textColor"])
        )
    }

    public static func clampFontScale(_ value: Double) -> Double {
        min(fontScaleRange.upperBound, max(fontScaleRange.lowerBound, value))
    }

    public static func clampLineScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultLineScale }
        let clamped = min(lineScaleRange.upperBound, max(lineScaleRange.lowerBound, value))
        return (clamped * 10).rounded() / 10
    }

    public static func clampBackdropOpacity(_ value: Double) -> Double {
        (min(backdropOpacityRange.upperBound, max(backdropOpacityRange.lowerBound, value)) * 100).rounded() / 100
    }

    /// 0.3…1.0, rounded to 0.01 (same rounding as the shell).
    public static func clampOpacity(_ value: Double) -> Double {
        (min(opacityRange.upperBound, max(opacityRange.lowerBound, value)) * 100).rounded() / 100
    }

    /// #10: the hover bar's ◐ cycles 100 % → 75 % → 50 % → 100 %.
    public static let opacitySteps: [Double] = [1.0, 0.75, 0.5]

    /// The next ◐ step: the first step below `current` (a value set elsewhere, e.g. 0.6, goes to 0.5), else 100 %.
    public static func nextOpacityStep(after current: Double) -> Double {
        opacitySteps.first { $0 < current - 0.001 } ?? opacitySteps[0]
    }
}

// MARK: - content

public enum SubtitlePhase: Equatable, Sendable { case hidden, paused, text }

public struct SubtitleLines: Equatable, Sendable {
    public var rowId: String
    /// Small dim line above (the source in bilingual mode), speaker-prefixed.
    public var secondary: String?
    /// Large line.
    public var primary: String?
    public var primaryIsTranslation: Bool
    /// D15: bilingual with a pending translation → keep one primary line of height.
    public var reservePrimary: Bool
    /// The primary line is a translation of synthetic audio. Kept for compatibility; since D13
    /// (desktop 1.0.10(11)) no 「AI 合成声音」 tag is drawn for it.
    public var synthetic: Bool
    /// 多语言字幕 (capability `captionLanguages`): the extra languages' lines under the primary, in the order the user
    /// picked them. Each shows the newest lines allowed by its slot. "" = still coming:
    /// the line keeps its height (like reservePrimary). [] = one language.
    public var extras: [String]

    public init(rowId: String, secondary: String?, primary: String?, primaryIsTranslation: Bool,
                reservePrimary: Bool = false, synthetic: Bool = false, extras: [String] = []) {
        self.rowId = rowId
        self.secondary = secondary
        self.primary = primary
        self.primaryIsTranslation = primaryIsTranslation
        self.reservePrimary = reservePrimary
        self.synthetic = synthetic
        self.extras = extras
    }

    /// The fade's change signature (SubtitleFade: 5 s after the last real change); extras count as changes too.
    public var signature: String {
        let base = "\(rowId)\u{1}\(secondary ?? "")\u{1}\(primary ?? "")"
        return extras.isEmpty ? base : base + "\u{1}" + extras.joined(separator: "\u{2}")
    }
}

public enum SubtitleContent {
    public static let pausedLabel = "已暂停"
    public static let previewLabel = "底部字幕会显示在这里"
    /// Preview sample (D16 + style): drawn with the current style so alignment, width, lines and plate show.
    /// 第20条: the sample's source line (shared with the island sample; not translated, it stands for speech).
    public static let previewSourceSample = "This is how your subtitles will look"
    public static let previewSample = SubtitleLines(rowId: "preview", secondary: previewSourceSample,
                                                    primary: previewLabel, primaryIsTranslation: true)
    /// 多语言字幕: sample extra-language lines (they stand for speech, so they are not translated; island labels 西 / 日).
    public static let previewExtraSamples: [(label: String, text: String)] = [
        ("西", "Así se verán tus subtítulos"),
        ("日", "字幕はこのように表示されます"),
    ]
    /// 第11条: the text itself now offers 解锁 on hover (capability `subtitleHoverUnlock`).
    public static let lockedToast = "已锁定，鼠标移到字幕上可解锁"
    /// 第11条: the capsule that unlocks locked subtitles.
    public static let unlockLabel = "解锁"

    public static func pausedLabel(_ locale: UILocale) -> String { Strings.text(pausedLabel, locale) }
    public static func lockedToast(_ locale: UILocale) -> String { Strings.text(lockedToast, locale) }
    public static func previewSample(_ locale: UILocale) -> SubtitleLines {
        var sample = previewSample
        sample.primary = Strings.text(previewLabel, locale)
        return sample
    }

    /// 多语言字幕: the sample with that many sample extra languages (原文 shows none).
    public static func previewSample(_ locale: UILocale, display: IslandDisplay, extraLanguages: Int) -> SubtitleLines {
        var sample = previewSample(locale, display: display)
        if display != .source { sample.extras = previewExtraSamples.prefix(max(0, extraLanguages)).map(\.text) }
        return sample
    }

    /// 第20条: the sample follows 字幕显示 — 双语 both lines, 原文 the source sample alone, 译文 the label alone.
    public static func previewSample(_ locale: UILocale, display: IslandDisplay) -> SubtitleLines {
        var sample = previewSample(locale)
        switch display {
        case .bilingual: break
        case .source:
            sample.primary = previewSourceSample
            sample.secondary = nil
            sample.primaryIsTranslation = false
        case .translation:
            sample.secondary = nil
        }
        return sample
    }

    public static func phase(armed: Bool, status: IslandStatus, meeting: Bool = false) -> SubtitlePhase {
        guard armed else { return .hidden }
        // A meeting with my microphone closed (paused) still shows everyone else's captions.
        if meeting, status == .paused { return .text }
        switch status {
        case .paused: return .paused
        case .recording, .processing: return .text
        case .idle, .connecting, .finished, .error: return .hidden
        }
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func prefix(_ row: CaptionRow) -> String {
        row.speaker.map { "\($0)：" } ?? ""
    }

    /// 多语言字幕: the extra languages' texts of a row ("" while one is still coming or ended empty: its line keeps its height).
    static func extras(_ row: CaptionRow) -> [String] {
        row.extraTranslations.map { clean($0.text) }
    }

    /// `holdSince` (第8条, bilingual only): when each source-only row was first seen (SourceOnlyClock.since); with
    /// it, the newest translated row stays up until a newer source-only row has waited `hold` (default 2.5 s)
    /// or two newer rows exist (BilingualHold.pick). nil: the newest row at once (the old rule).
    public static func lines(rows: [CaptionRow], display: IslandDisplay, now: Date = Date(),
                             holdSince: [String: Date]? = nil, hold: TimeInterval = BilingualHold.defaultHold) -> SubtitleLines? {
        switch display {
        case .source:
            guard let row = rows.last(where: { !clean($0.source).isEmpty }) else { return nil }
            return SubtitleLines(rowId: row.id, secondary: nil, primary: prefix(row) + clean(row.source),
                                 primaryIsTranslation: false)
        case .translation:
            // The newest row that has a translation: the previous finished
            // translation stays up while the next sentence's source streams (D15).
            guard let row = rows.last(where: { !clean($0.translation).isEmpty }) else { return nil }
            return SubtitleLines(rowId: row.id, secondary: nil, primary: prefix(row) + clean(row.translation),
                                 primaryIsTranslation: true, synthetic: row.synthetic, extras: extras(row))
        case .bilingual:
            let picked: CaptionRow?
            if let holdSince {
                picked = BilingualHold.pick(rows: rows, now: now, sourceOnlySince: holdSince, hold: hold).map { rows[$0.index] }
            } else {
                picked = rows.last(where: { !clean($0.source).isEmpty || !clean($0.translation).isEmpty })
            }
            guard let row = picked else { return nil }
            let source = clean(row.source), translation = clean(row.translation)
            let secondary = source.isEmpty ? nil : prefix(row) + source
            var primary = translation.isEmpty ? nil : translation
            // No source line to carry the speaker: put it on the translation.
            if secondary == nil, let text = primary { primary = prefix(row) + text }
            // BilingualHold picked the row by its primary translation alone; the extras just come with it.
            return SubtitleLines(rowId: row.id, secondary: secondary, primary: primary, primaryIsTranslation: true,
                                 reservePrimary: primary == nil && secondary != nil,
                                 synthetic: row.synthetic && primary != nil, extras: extras(row))
        }
    }
}

// MARK: - bilingual hold (第8条)

/// When each row was first seen with a source and no translation yet (rows that got a translation, or left
/// the snapshot, are forgotten).
public struct SourceOnlyClock: Equatable, Sendable {
    public private(set) var since: [String: Date] = [:]

    public init() {}

    public mutating func observe(_ rows: [CaptionRow], now: Date) {
        var next: [String: Date] = [:]
        for row in rows where BilingualHold.hasSource(row) && !BilingualHold.hasTranslation(row) {
            next[row.id] = since[row.id] ?? now
        }
        if next != since { since = next }
    }
}

/// Bilingual captions (bottom subtitles and the island strip): a finished translation does not vanish the
/// moment the next sentence's source starts. The newest row with a translation (and its source) stays up;
/// a newer source-only row takes over once it has been source-only for `sourceOnlyHold`, or at once when
/// there are two or more newer rows.
public enum BilingualHold {
    /// 第8条 default (N5: 2.5 s stays the default; the user can pick 1.5 / 2.5 / 4 s in 字幕与显示).
    public static let defaultHold: TimeInterval = 2.5
    /// Kept for older call sites: the default hold.
    public static let sourceOnlyHold: TimeInterval = defaultHold
    /// N5 (capability `bilingualHold`): `island.config.subtitles.bilingualHold` is clamped to this range and
    /// rounded to 0.1 s (the shell clamps the same way).
    public static let holdRange: ClosedRange<Double> = 0.5 ... 8

    public static func clampHold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHold }
        return (min(holdRange.upperBound, max(holdRange.lowerBound, value)) * 10).rounded() / 10
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    static func hasSource(_ row: CaptionRow) -> Bool { !trimmed(row.source).isEmpty }
    static func hasTranslation(_ row: CaptionRow) -> Bool { !trimmed(row.translation).isEmpty }
    static func hasText(_ row: CaptionRow) -> Bool { hasSource(row) || hasTranslation(row) }

    /// The row to show (index into `rows`) and, while an older translated row is held, when the newer
    /// source-only row takes over. A row missing from `sourceOnlySince` counts as first seen `now`.
    /// `hold`: how long a newer source-only row waits (the user setting, default `defaultHold`); two or more
    /// newer rows still switch at once whatever the hold.
    public static func pick(rows: [CaptionRow], now: Date, sourceOnlySince: [String: Date],
                            hold: TimeInterval = defaultHold) -> (index: Int, switchAt: Date?)? {
        guard let newest = rows.lastIndex(where: hasText) else { return nil }
        guard let translated = rows.lastIndex(where: hasTranslation), translated < newest else { return (newest, nil) }
        let newer = rows[(translated + 1)...].filter(hasText).count
        if newer >= 2 { return (newest, nil) }
        let switchAt = (sourceOnlySince[rows[newest].id] ?? now).addingTimeInterval(hold)
        return now >= switchAt ? (newest, nil) : (translated, switchAt)
    }
}

// MARK: - fade

/// Text fades out `hold` seconds after its last real change (a hovered bar keeps it up).
public struct SubtitleFade: Equatable, Sendable {
    public static let hold: TimeInterval = 5

    public private(set) var signature = ""
    public private(set) var changedAt = Date.distantPast

    public init() {}

    /// true when the signature changed (resets the hold). Elapsed-only snapshots never change it.
    @discardableResult
    public mutating func note(_ signature: String, at now: Date) -> Bool {
        guard signature != self.signature else { return false }
        self.signature = signature
        changedAt = now
        return true
    }

    public func isShowing(at now: Date, hovering: Bool) -> Bool {
        hovering || now < deadline
    }

    public var deadline: Date { changedAt.addingTimeInterval(Self.hold) }
}

// MARK: - text fitting

public enum SubtitleTail {
    public static let ellipsis = "…"

    /// `text` itself when it fits; else "…" + the longest suffix such that
    /// ("…" + suffix) fits (binary search over Character offsets; assumes
    /// `fits` is monotonic in suffix length). "" stays "".
    public static func fit(_ text: String, fits: (String) -> Bool) -> String {
        if text.isEmpty || fits(text) { return text }
        let characters = Array(text)
        var low = 0, high = characters.count - 1 // suffix lengths; `low` always fits (or is 0)
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(ellipsis + String(characters.suffix(mid))) { low = mid } else { high = mid - 1 }
        }
        return ellipsis + String(characters.suffix(low))
    }
}

// MARK: - Mac 多屏字幕 (capability `subtitleScreens`)

/// `island.config.subtitles.screens`: where the bottom subtitles show. `all` = every connected display, also the ones
/// plugged in later; `displays` = those displays (CGDisplay UUIDs, stable across reconnects, like `islandScreen`), at
/// least one. One display chosen = single-screen mode on that display.
public enum SubtitleScreens: Equatable, Sendable {
    case all
    case displays([String])

    public static let allWire = "all"

    /// Lenient: `"all"`, or an array of UUID strings (any case; kept upper-case, duplicates and bad entries dropped).
    /// An empty result, or anything else, is nil (the current choice is kept).
    public init?(wire: Any?) {
        if let raw = wire as? String {
            guard raw == Self.allWire else { return nil }
            self = .all
            return
        }
        guard let list = wire as? [Any] else { return nil }
        var uuids: [String] = []
        for entry in list {
            guard let raw = entry as? String, let uuid = IslandScreenTarget.normalizedUUID(raw), !uuids.contains(uuid) else { continue }
            uuids.append(uuid)
        }
        guard !uuids.isEmpty else { return nil }
        self = .displays(uuids)
    }

    public var wireValue: Any {
        switch self {
        case .all: return Self.allWire
        case let .displays(uuids): return uuids
        }
    }
}

/// Mac 多屏字幕: which connected displays get a copy of the bottom subtitles. Pure (the coordinator maps NSScreen.screens
/// to descriptors), so the all / chosen / unplugged / re-plugged rules are unit-tested over fake screen lists.
public enum SubtitleScreenSet {
    /// The CGDirectDisplayIDs that each show a copy, in `screens` order (NSScreen order: menu-bar display first). nil =
    /// one copy placed as before multi-screen (lastDisplayId → preferredDisplayId → main): no choice was ever sent, or
    /// none of the chosen displays is connected (the subtitles never vanish because their display was unplugged).
    /// Stateless: a chosen display that is plugged back in is in the set again on the next resolve.
    public static func resolve(_ selection: SubtitleScreens?, screens: [ScreenDescriptor]) -> [UInt32]? {
        guard let selection else { return nil }
        let ids: [UInt32]
        switch selection {
        case .all:
            ids = screens.map(\.id)
        case let .displays(uuids):
            ids = screens.filter { screen in uuids.contains { $0.caseInsensitiveCompare(screen.uuid) == .orderedSame } }.map(\.id)
        }
        var unique: [UInt32] = []
        for id in ids where !unique.contains(id) { unique.append(id) }
        return unique.isEmpty ? nil : unique
    }
}

// MARK: - layout (points, AppKit global coordinates: origin bottom-left)

public struct SubtitleScreen: Equatable, Sendable {
    public var id: UInt32
    public var frame: CGRect
    public var visibleFrame: CGRect

    public init(id: UInt32, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public struct SubtitleMetrics: Equatable, Sendable {
    public static let platePadH: CGFloat = 18
    public static let platePadV: CGFloat = 8
    public static let barHeight: CGFloat = 32
    public static let barGap: CGFloat = 8
    public static let edge: CGFloat = 8
    /// 615 since 第9条 (暂停/继续 and 结束); 530 since #10 (the 「⠿ 移动」 pill and the ◐ button; 460 before).
    public static let barMinWidth: CGFloat = 615
    /// A meeting adds the microphone button (开麦 / 关麦 / 举手) to the hover bar (its 离开会议 takes the
    /// place of 暂停 + 结束).
    public static let meetingBarExtraWidth: CGFloat = 40

    /// Hover bar width for this session (the bar stays a fixed width, centred on the anchor).
    public static func barWidth(meeting: Bool) -> CGFloat {
        meeting ? barMinWidth + meetingBarExtraWidth : barMinWidth
    }

    /// Extra hover-bar width for labels longer than the Chinese ones (原文 / 译文 / 双语, 背景).
    /// 简体 / 繁體 keep the original layout; LunaAudioHelperTests measures the bar per locale.
    public static func barExtraWidth(_ locale: UILocale) -> CGFloat {
        switch locale {
        case .zhHans, .zhHant: return 0
        case .en: return 125
        case .ja, .ko: return 20
        }
    }

    public static func barWidth(meeting: Bool, locale: UILocale) -> CGFloat {
        barWidth(meeting: meeting) + barExtraWidth(locale)
    }
    public static let minTextWidth: CGFloat = 240

    /// Primary font size at fontScale 1 (30 pt; SubtitleLayout.primaryBase(screenHeight:) on larger screens).
    public static let defaultPrimaryBase: CGFloat = 30

    public var fontScale: Double
    /// Lines per caption line (1…3; each of the source and translation lines).
    public var maxLines: Int
    public var primaryBase: CGFloat
    public var primaryFontSize: CGFloat
    public var secondaryFontSize: CGFloat
    public var primaryLineHeight: CGFloat
    public var secondaryLineHeight: CGFloat
    public let display: IslandDisplay
    /// 多语言字幕: extra-language slots the window keeps room for (SubtitleLayout.effectiveLayout may
    /// show fewer than the snapshot carries). 0 = one language, the layout of before.
    public var extraLines: Int
    public fileprivate(set) var secondTranslationMaxLines: Int
    public fileprivate(set) var thirdTranslationMaxLines: Int
    public var equalTranslationSize: Bool
    public let sourceScale: Double
    public let primaryScale: Double
    public let extraScale: Double
    public let sameSize: Bool
    /// Default extra-language size as a fraction of the unadjusted primary size.
    public static let extraFontRatio: CGFloat = 0.73
    public var extraFontSize: CGFloat
    public var extraLineHeight: CGFloat

    /// `primaryBase`: the primary size at 100% overall and line scale, adapted to the display.
    public init(fontScale: Double, maxLines: Int = SubtitleConfig.defaultMaxLines,
                primaryBase: CGFloat = SubtitleMetrics.defaultPrimaryBase, extraLines: Int = 0, equalTranslationSize: Bool = false,
                sourceScale: Double = SubtitleConfig.defaultLineScale, primaryScale: Double = SubtitleConfig.defaultLineScale,
                extraScale: Double = SubtitleConfig.defaultLineScale, sameSize: Bool = false,
                display: IslandDisplay = .bilingual,
                secondTranslationMaxLines: Int = SubtitleConfig.defaultExtraMaxLines,
                thirdTranslationMaxLines: Int = SubtitleConfig.defaultExtraMaxLines) {
        self.fontScale = fontScale
        self.display = display
        self.maxLines = min(SubtitleConfig.maxLinesRange.upperBound, max(SubtitleConfig.maxLinesRange.lowerBound, maxLines))
        self.primaryBase = primaryBase
        self.extraLines = min(CaptionTranslation.maxEntries - 1, max(0, extraLines))
        let extraRange = SubtitleConfig.extraMaxLinesRange
        self.secondTranslationMaxLines = extraRange.contains(secondTranslationMaxLines)
            ? secondTranslationMaxLines : SubtitleConfig.defaultExtraMaxLines
        self.thirdTranslationMaxLines = extraRange.contains(thirdTranslationMaxLines)
            ? thirdTranslationMaxLines : SubtitleConfig.defaultExtraMaxLines
        self.sourceScale = SubtitleConfig.clampLineScale(sourceScale)
        self.primaryScale = SubtitleConfig.clampLineScale(primaryScale)
        self.extraScale = SubtitleConfig.clampLineScale(extraScale)
        self.sameSize = sameSize
        self.equalTranslationSize = equalTranslationSize
        let fs = CGFloat(fontScale)
        let overallSize = primaryBase * fs
        primaryFontSize = overallSize * CGFloat(self.primaryScale)
        secondaryFontSize = sameSize ? primaryFontSize : primaryBase * 17 / 30 * fs * CGFloat(self.sourceScale)
        extraFontSize = (sameSize || equalTranslationSize) ? primaryFontSize : overallSize * Self.extraFontRatio * CGFloat(self.extraScale)
        primaryLineHeight = (primaryFontSize * 1.28).rounded(.up)
        secondaryLineHeight = (secondaryFontSize * 1.32).rounded(.up)
        extraLineHeight = (sameSize || equalTranslationSize) ? primaryLineHeight : (extraFontSize * 1.3).rounded(.up)
    }

    /// The same metrics with another line count (SubtitleLayout.effectiveMaxLines).
    public func withMaxLines(_ lines: Int) -> SubtitleMetrics {
        SubtitleMetrics(fontScale: fontScale, maxLines: lines, primaryBase: primaryBase, extraLines: extraLines,
                        equalTranslationSize: equalTranslationSize, sourceScale: sourceScale, primaryScale: primaryScale,
                        extraScale: extraScale, sameSize: sameSize, display: display,
                        secondTranslationMaxLines: secondTranslationMaxLines, thirdTranslationMaxLines: thirdTranslationMaxLines)
    }

    /// The same metrics with room for another number of extra-language lines (SubtitleLayout.effectiveLayout).
    public func withExtraLines(_ extras: Int) -> SubtitleMetrics {
        SubtitleMetrics(fontScale: fontScale, maxLines: maxLines, primaryBase: primaryBase, extraLines: extras,
                        equalTranslationSize: equalTranslationSize, sourceScale: sourceScale, primaryScale: primaryScale,
                        extraScale: extraScale, sameSize: sameSize, display: display,
                        secondTranslationMaxLines: secondTranslationMaxLines, thirdTranslationMaxLines: thirdTranslationMaxLines)
    }

    public func maxLines(forExtraAt index: Int) -> Int {
        index == 0 ? secondTranslationMaxLines : thirdTranslationMaxLines
    }

    public func extraSlotHeight(at index: Int) -> CGFloat {
        CGFloat(maxLines(forExtraAt: index)) * extraLineHeight
    }

    public var primaryStrokeWidth: CGFloat { max(2, primaryFontSize * 0.09) }
    /// Thinner than the primary ratio: a wider stroke fills the gaps inside dense CJK glyphs at 17 pt.
    public var secondaryStrokeWidth: CGFloat { max(1.2, secondaryFontSize * 0.07) }
    /// Between the secondary and the primary stroke ratios.
    public var extraStrokeWidth: CGFloat { max(1.5, extraFontSize * 0.08) }
    /// Source-only mode historically uses the full-size slot. Keep that base when applying the source scale.
    public var sourceOnlyFontSize: CGFloat { sameSize ? primaryFontSize : primaryBase * CGFloat(fontScale * sourceScale) }
    public var sourceOnlyLineHeight: CGFloat { (sourceOnlyFontSize * 1.28).rounded(.up) }
    public var sourceOnlyStrokeWidth: CGFloat { max(2, sourceOnlyFontSize * 0.09) }
    public var columnFontSize: CGFloat { display == .source ? sourceOnlyFontSize : primaryFontSize }
    public var lineGap: CGFloat { lineGap(for: display) }

    private func lineGap(for display: IslandDisplay) -> CGFloat {
        guard display != .source else { return 0 }
        let source = display == .bilingual ? secondaryFontSize : 0
        let extra = extraLines > 0 ? extraFontSize : 0
        return max(primaryFontSize, source, extra) * 4 / 30
    }

    /// The plate's outside width matches the clamped preset column. Vertical slots are independent of text.
    public func fixedPlateSize(textWidth: CGFloat, display: IslandDisplay) -> CGSize {
        let lineGap = lineGap(for: display)
        let primary = CGFloat(maxLines) * (display == .source ? sourceOnlyLineHeight : primaryLineHeight) + 2 * Self.platePadV
        let extras = display == .source ? 0 : (0..<extraLines).reduce(CGFloat.zero) { height, index in
            height + lineGap + extraSlotHeight(at: index)
        }
        let secondary = display == .bilingual ? CGFloat(maxLines) * secondaryLineHeight + lineGap : 0
        return CGSize(width: textWidth, height: primary + secondary + extras)
    }

    public var textBlockMaxHeight: CGFloat {
        fixedPlateSize(textWidth: 0, display: display).height
    }
    public var windowHeight: CGFloat {
        Self.edge + Self.barHeight + Self.barGap + textBlockMaxHeight + Self.edge
    }
}

public enum SubtitleLayout {
    /// Of screen.frame.height, above visibleFrame.minY (clears the Dock).
    public static let bottomFraction: CGFloat = 0.08
    public static let widthFraction: CGFloat = 0.60

    /// Screen-size adaptation: the primary font size at fontScale 1 for a screen of this (frame) height:
    /// 30 pt up to 900 pt high (never smaller: small point sizes already carry the user's 「更大字体」 choice),
    /// growing with √height to at most 38 pt (2560x1440 and up), in 0.5 pt steps.
    public static func primaryBase(screenHeight: CGFloat) -> CGFloat {
        let raw = SubtitleMetrics.defaultPrimaryBase * sqrt(max(1, screenHeight) / 900)
        return (min(38, max(SubtitleMetrics.defaultPrimaryBase, raw)) * 2).rounded() / 2
    }

    /// primaryBase for a whole screen: the height, but at most width / 1.5, so a portrait (or narrower than
    /// 3:2) display, whose column is a fraction of its narrow width, does not get the big-screen font
    /// (1080x1920 → 30, not 38). Every ≥ 3:2 landscape screen (MacBooks 1512x982 / 1728x1117, 16:9, 21:9)
    /// keeps primaryBase(screenHeight:) of its height.
    public static func primaryBase(screenSize: CGSize) -> CGFloat {
        primaryBase(screenHeight: min(screenSize.height, screenSize.width / 1.5))
    }

    /// Width cap independent of position (`fraction`: the width preset, default 标准 60 %).
    /// `primaryFontSize` (screen-size adaptation): also capped at the preset's emCap ems of it, never below
    /// 420; nil = the plain fraction (the cap before the adaptation).
    public static func maxTextWidth(screen: SubtitleScreen, fraction: CGFloat = widthFraction,
                                    primaryFontSize: CGFloat? = nil) -> CGFloat {
        let vf = screen.visibleFrame
        var preferred = screen.frame.width * fraction
        if let primaryFontSize { preferred = min(preferred, SubtitleWidth.emCap(fraction: fraction) * primaryFontSize) }
        return min(vf.width - 32 - 2 * SubtitleMetrics.platePadH, max(420, preferred))
    }

    /// Horizontal clamp half-width: the hover bar (+ edge), or, pinned to an edge, the whole preset column
    /// (its outer edge then sits `edge` from the visible frame's edge).
    static func clampHalfWidth(metrics: SubtitleMetrics, in screen: SubtitleScreen, barWidth: CGFloat,
                               edgePinned: SubtitleEdge?, fraction: CGFloat) -> CGFloat {
        guard edgePinned != nil else { return barWidth / 2 + SubtitleMetrics.edge }
        let column = maxTextWidth(screen: screen, fraction: fraction, primaryFontSize: metrics.columnFontSize) + 2 * SubtitleMetrics.platePadH
        return max(barWidth, column) / 2 + SubtitleMetrics.edge
    }

    /// Keeps the hover bar (`barWidth`, default barMinWidth) + edge on screen horizontally and the window vertically.
    /// `topInset`: room kept free below the menu bar (the top island when it shows on this screen, #10).
    /// `edgePinned` (corner presets, SubtitlePosition.edgePin): x goes to that edge's clamp with the whole
    /// `fraction` column on screen; nil keeps a raw point's x (only the bar is kept on screen).
    public static func clampAnchor(_ anchor: CGPoint, metrics: SubtitleMetrics, in screen: SubtitleScreen,
                                   barWidth: CGFloat = SubtitleMetrics.barMinWidth, topInset: CGFloat = 0,
                                   edgePinned: SubtitleEdge? = nil, fraction: CGFloat = widthFraction) -> CGPoint {
        let vf = screen.visibleFrame
        let half = clampHalfWidth(metrics: metrics, in: screen, barWidth: barWidth, edgePinned: edgePinned, fraction: fraction)
        let minX = vf.minX + half, maxX = vf.maxX - half
        let pinnedX: CGFloat? = edgePinned.map { $0 == .left ? minX : maxX }
        if let pinnedX, minX <= maxX {
            let minY = vf.minY + SubtitleMetrics.edge
            let maxY = vf.maxY - max(0, topInset) - metrics.windowHeight + SubtitleMetrics.edge
            return CGPoint(x: pinnedX, y: minY <= maxY ? min(maxY, max(minY, anchor.y)) : minY)
        }
        let x = minX <= maxX ? min(maxX, max(minX, anchor.x)) : vf.midX
        let minY = vf.minY + SubtitleMetrics.edge
        let maxY = vf.maxY - max(0, topInset) - metrics.windowHeight + SubtitleMetrics.edge
        let y = minY <= maxY ? min(maxY, max(minY, anchor.y)) : minY
        return CGPoint(x: x, y: y)
    }

    /// #10 方案 5: an anchor at (or within this of) the top clamp is top-docked (屏幕上方): the first line sits
    /// right under the menu bar (or the island) and new lines grow downward.
    public static let topDockTolerance: CGFloat = 24

    public static func isTopDocked(_ anchor: CGPoint, metrics: SubtitleMetrics, in screen: SubtitleScreen,
                                   topInset: CGFloat = 0) -> Bool {
        let vf = screen.visibleFrame
        let minY = vf.minY + SubtitleMetrics.edge
        let maxY = vf.maxY - max(0, topInset) - metrics.windowHeight + SubtitleMetrics.edge
        // A screen too short to tell top from bottom never docks at the top.
        guard maxY - minY > 2 * topDockTolerance else { return false }
        return anchor.y >= maxY - topDockTolerance
    }

    /// Top-docked text block top (screen coordinates): just below the hover bar's place at the window top.
    public static func topDockedContentTop(windowFrame: CGRect) -> CGFloat {
        windowFrame.maxY - SubtitleMetrics.edge - SubtitleMetrics.barHeight - SubtitleMetrics.barGap
    }

    /// #10 方案 2: a drop within this of the visible frame's vertical centre line snaps onto it.
    public static let centreSnapDistance: CGFloat = 24

    public static func snappedToCentre(_ anchor: CGPoint, in screen: SubtitleScreen) -> CGPoint {
        guard snapsToCentre(anchor, in: screen) else { return anchor }
        return CGPoint(x: screen.visibleFrame.midX, y: anchor.y)
    }

    /// A drop at `anchor` would snap onto the centre line (the drag shows the guide line then).
    public static func snapsToCentre(_ anchor: CGPoint, in screen: SubtitleScreen) -> Bool {
        abs(anchor.x - screen.visibleFrame.midX) <= centreSnapDistance
    }

    /// Width of the centre guide line shown while a drag would snap.
    public static let centreGuideWidth: CGFloat = 2

    /// The centre guide line (screen coordinates): the visible frame's vertical centre line, its full height.
    public static func centreGuideRect(in screen: SubtitleScreen) -> CGRect {
        let vf = screen.visibleFrame
        return CGRect(x: vf.midX - centreGuideWidth / 2, y: vf.minY, width: centreGuideWidth, height: vf.height)
    }

    /// #10 方案 7: how long the one-time 「拖这里可以移动字幕」 hint stays (hovering, a drag or locking ends it sooner).
    public static let moveHintDuration: TimeInterval = 8

    /// Text near a screen edge wraps sooner instead of leaving the screen.
    public static func effectiveTextWidth(anchor: CGPoint, screen: SubtitleScreen, fraction: CGFloat = widthFraction,
                                          primaryFontSize: CGFloat? = nil) -> CGFloat {
        let vf = screen.visibleFrame
        let room = 2 * min(anchor.x - vf.minX, vf.maxX - anchor.x) - 2 * SubtitleMetrics.platePadH - 2 * SubtitleMetrics.edge
        return max(SubtitleMetrics.minTextWidth, min(maxTextWidth(screen: screen, fraction: fraction, primaryFontSize: primaryFontSize), room))
    }

    /// Screen-size adaptation (display only, the saved 行数 is untouched): fewer lines while the window would
    /// take more than half of the visible frame's height (1280x800 / 1024x640 at large A±); never below 1.
    /// Independent of the island's reserve, so the line count does not flip when the island shows or hides.
    public static func effectiveMaxLines(metrics: SubtitleMetrics, in screen: SubtitleScreen) -> Int {
        effectiveLayout(metrics: metrics, in: screen).maxLines
    }

    /// Fit half of the visible frame. Shorten extra slots before dropping a language (last selected
    /// first), then reduce the primary/source line count. The saved settings stay untouched.
    public static func effectiveLayout(metrics: SubtitleMetrics, in screen: SubtitleScreen) -> SubtitleMetrics {
        let limit = 0.5 * screen.visibleFrame.height
        var fit = metrics
        if fit.display == .source { fit.extraLines = 0 }
        if fit.extraLines > 1, fit.windowHeight > limit {
            fit.thirdTranslationMaxLines = SubtitleConfig.defaultExtraMaxLines
        }
        if fit.extraLines > 0, fit.windowHeight > limit {
            fit.secondTranslationMaxLines = SubtitleConfig.defaultExtraMaxLines
        }
        while fit.extraLines > 0, fit.windowHeight > limit {
            fit.extraLines -= 1
            if fit.extraLines == 1 {
                // Removing the third slot also frees its gap. The second slot may now wrap again.
                fit.secondTranslationMaxLines = metrics.secondTranslationMaxLines
                if fit.windowHeight > limit {
                    fit.secondTranslationMaxLines = SubtitleConfig.defaultExtraMaxLines
                }
            }
        }
        while fit.maxLines > 1, fit.windowHeight > limit { fit.maxLines -= 1 }
        return fit
    }

    /// How close (pt) a drop must come to an edge-pinned column's anchor to stay pinned (drag jitter).
    public static let edgePinTolerance: CGFloat = 24

    /// The position to save for a clamped anchor: the edge sentinels survive later size changes (island
    /// shown / hidden, A±, 行数, screen-adaptive font, another display): y = 1 when top-docked, y = 0 at the
    /// bottom clamp; x = 0 / 1 when dropped against the left / right clamp, which pins the column to that
    /// edge. `pinnedEdge`: the edge the column was pinned to before the drag; a drop within edgePinTolerance
    /// of that edge's pinned place keeps the pin (vertical drags with a little sideways drift). A column that
    /// was not pinned there is never pinned by that band. Otherwise normalized(anchor).
    public static func persistedPosition(anchor: CGPoint, metrics: SubtitleMetrics, in screen: SubtitleScreen,
                                         barWidth: CGFloat = SubtitleMetrics.barMinWidth, topInset: CGFloat = 0,
                                         pinnedEdge: SubtitleEdge? = nil,
                                         fraction: CGFloat = widthFraction) -> SubtitlePosition {
        let vf = screen.visibleFrame
        let plain = normalized(anchor, in: screen)
        var y = plain.y
        if isTopDocked(anchor, metrics: metrics, in: screen, topInset: topInset) {
            y = 1
        } else if anchor.y <= vf.minY + SubtitleMetrics.edge + 0.5 {
            y = 0
        }
        var x = plain.x
        let barHalf = clampHalfWidth(metrics: metrics, in: screen, barWidth: barWidth, edgePinned: nil, fraction: fraction)
        let pinHalf = clampHalfWidth(metrics: metrics, in: screen, barWidth: barWidth, edgePinned: .left, fraction: fraction)
        if vf.minX + barHalf < vf.maxX - barHalf {
            if anchor.x <= vf.minX + barHalf + 0.5
                || (pinnedEdge == .left && abs(anchor.x - (vf.minX + pinHalf)) <= edgePinTolerance) {
                x = 0
            } else if anchor.x >= vf.maxX - barHalf - 0.5
                || (pinnedEdge == .right && abs(anchor.x - (vf.maxX - pinHalf)) <= edgePinTolerance) {
                x = 1
            }
        }
        return SubtitlePosition(x: x, y: y)
    }

    public static func windowSize(metrics: SubtitleMetrics, textWidth: CGFloat,
                                  barWidth: CGFloat = SubtitleMetrics.barMinWidth) -> CGSize {
        CGSize(width: max(textWidth + 2 * SubtitleMetrics.platePadH, barWidth) + 2 * SubtitleMetrics.edge,
               height: metrics.windowHeight)
    }

    public static func defaultAnchor(screen: SubtitleScreen) -> CGPoint {
        CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + bottomFraction * screen.frame.height)
    }

    public static func normalized(_ anchor: CGPoint, in screen: SubtitleScreen) -> SubtitlePosition {
        let vf = screen.visibleFrame
        return SubtitlePosition(x: vf.width > 0 ? Double((anchor.x - vf.minX) / vf.width) : 0.5,
                                y: vf.height > 0 ? Double((anchor.y - vf.minY) / vf.height) : 0)
    }

    public static func anchor(_ position: SubtitlePosition, in screen: SubtitleScreen) -> CGPoint {
        let vf = screen.visibleFrame
        return CGPoint(x: vf.minX + CGFloat(position.x) * vf.width, y: vf.minY + CGFloat(position.y) * vf.height)
    }

    /// The anchor is the bottom-centre of the text plate, `edge` above the window bottom.
    public static func windowFrame(anchor: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: anchor.x - size.width / 2, y: anchor.y - SubtitleMetrics.edge, width: size.width, height: size.height)
    }

    public static func anchor(fromWindowFrame frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX, y: frame.minY + SubtitleMetrics.edge)
    }

    /// frame.contains, else the screen with the nearest frame centre; empty → nil.
    public static func screen(containing point: CGPoint, in screens: [SubtitleScreen]) -> SubtitleScreen? {
        if let hit = screens.first(where: { $0.frame.contains(point) }) { return hit }
        return screens.min { hypot($0.frame.midX - point.x, $0.frame.midY - point.y) < hypot($1.frame.midX - point.x, $1.frame.midY - point.y) }
    }

    /// Screen order: placement.lastDisplayId (if connected) → preferredDisplayId
    /// → mainDisplayId → screens.first. position = placement.positions[screen.id].
    public static func resolve(screens: [SubtitleScreen], placement: SubtitlePlacement,
                               preferredDisplayId: UInt32?, mainDisplayId: UInt32?) -> (screen: SubtitleScreen, position: SubtitlePosition?)? {
        let order = [placement.lastDisplayId, preferredDisplayId, mainDisplayId].compactMap { $0 }
        let screen = order.lazy.compactMap { id in screens.first { $0.id == id } }.first ?? screens.first
        guard let screen else { return nil }
        return (screen, placement.positions[screen.id])
    }

    /// Mac 多屏字幕: a copy that belongs to one display (`subtitles.screens`) is laid out there only, at that display's
    /// own saved position (per-display placement, decision M2-A); nil while that display is not connected.
    public static func resolve(screens: [SubtitleScreen], placement: SubtitlePlacement,
                               pinnedDisplayId: UInt32) -> (screen: SubtitleScreen, position: SubtitlePosition?)? {
        guard let screen = screens.first(where: { $0.id == pinnedDisplayId }) else { return nil }
        return (screen, placement.positions[screen.id])
    }

    /// D9: id of the display resolve() would pick with no lastDisplayId (preferred → main → first).
    public static func fallbackDisplayId(screens: [SubtitleScreen], preferredDisplayId: UInt32?, mainDisplayId: UInt32?) -> UInt32? {
        resolve(screens: screens, placement: SubtitlePlacement(), preferredDisplayId: preferredDisplayId,
                mainDisplayId: mainDisplayId)?.screen.id
    }

    /// Content rect (screen coordinates) of a text block of `size`, bottom-anchored at `anchor`.
    /// Centred on anchor.x; left / right put the block against that edge of the
    /// column (textWidth + plate padding, centred on the anchor), so the text's
    /// left / right edge stays put while captions grow.
    /// `topEdge` (top-docked, see topDockedContentTop): the block hangs from it instead of sitting on the anchor.
    public static func contentRect(anchor: CGPoint, size: CGSize, alignment: SubtitleAlignment = .center,
                                   textWidth: CGFloat = 0, topEdge: CGFloat? = nil) -> CGRect {
        let halfColumn = max(size.width, textWidth + 2 * SubtitleMetrics.platePadH) / 2
        let x: CGFloat
        switch alignment {
        case .center: x = anchor.x - size.width / 2
        case .left: x = anchor.x - halfColumn
        case .right: x = anchor.x + halfColumn - size.width
        }
        return CGRect(x: x, y: topEdge.map { $0 - size.height } ?? anchor.y, width: size.width, height: size.height)
    }

    /// 第11条: the 解锁 capsule (screen coordinates) of `size` in the hover bar's slot, vertically centred, lined
    /// up with the text's aligned edge (left / right: the text edge inside the plate padding; centre: the
    /// text's centre) and kept inside the window.
    public static func unlockRect(slot: CGRect, contentRect: CGRect, alignment: SubtitleAlignment, size: CGSize,
                                  windowFrame: CGRect) -> CGRect {
        let x: CGFloat
        switch alignment {
        case .left: x = contentRect.minX + SubtitleMetrics.platePadH
        case .center: x = contentRect.midX - size.width / 2
        case .right: x = contentRect.maxX - SubtitleMetrics.platePadH - size.width
        }
        let minX = windowFrame.minX + SubtitleMetrics.edge, maxX = windowFrame.maxX - SubtitleMetrics.edge - size.width
        let clamped = minX <= maxX ? min(maxX, max(minX, x)) : x
        return CGRect(x: clamped, y: slot.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Hover bar rect (screen coordinates) where it would appear now: a fixed
    /// barMinWidth (capped to the window's inner width, never following the
    /// text width), centred on anchor.x, barGap above the content.
    public static func barRect(anchor: CGPoint, contentRect: CGRect, windowFrame: CGRect,
                               barWidth: CGFloat = SubtitleMetrics.barMinWidth) -> CGRect {
        let contentTop = contentRect.isNull ? anchor.y : contentRect.maxY
        let width = min(barWidth, windowFrame.width - 2 * SubtitleMetrics.edge)
        return CGRect(x: anchor.x - width / 2, y: contentTop + SubtitleMetrics.barGap, width: width, height: SubtitleMetrics.barHeight)
    }

    /// Bar bottom above the window bottom while the bar stays visible: the
    /// first (fresh) value is kept, so the bar does not move under the pointer
    /// when captions wrap / change or the font scale changes; only lowered when
    /// a smaller window (A−) would cut it off.
    public static func frozenBarOffset(_ frozen: CGFloat?, fresh: CGRect, windowFrame: CGRect) -> CGFloat {
        let top = windowFrame.height - SubtitleMetrics.edge - SubtitleMetrics.barHeight
        return max(0, min(frozen ?? (fresh.minY - windowFrame.minY), top))
    }

    /// Screen rect → window-local rect with a top-left origin.
    public static func flippedLocalRect(_ rect: CGRect, windowFrame: CGRect) -> CGRect {
        guard !rect.isNull else { return .null }
        return CGRect(x: rect.minX - windowFrame.minX, y: windowFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}
