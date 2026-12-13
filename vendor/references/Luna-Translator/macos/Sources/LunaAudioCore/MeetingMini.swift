import CoreGraphics
import Foundation

// 第21条 最小化会议 → 会议小窗 (capability `meetingMini`, PROTOCOL.md § Meeting mini window).
//
// While a live meeting's main window sits in the Dock (or is hidden), a small floating card shows the meeting:
// its code, a live dot and the elapsed time, my microphone (正在说话 / 已开麦 / 已闭麦, 全体禁言 → 举手), a click on
// the card = 返回会议 (openMain), and a small 离开 (stop: Electron brings the window back and the page opens its
// leave confirmation; never a silent leave). No captions: the island / bottom subtitles keep the user's setting.
// The card is movable; its position is remembered per display (Electron saves it, like the subtitles').
// This file is pure (no AppKit): config, visibility rule, view model, geometry — all unit tested.

/// `island.config.meetingMini`: `enabled` (strict JSON boolean) is required; `positions` / `lastDisplayId` are the
/// saved placement (same shape and rules as the subtitles' `placement`).
public struct MeetingMiniConfig: Equatable, Sendable {
    public var enabled: Bool
    public var placement: SubtitlePlacement

    public init(enabled: Bool, placement: SubtitlePlacement = SubtitlePlacement()) {
        self.enabled = enabled
        self.placement = placement
    }

    /// nil when the value is not an object with a boolean `enabled` (the current config is kept).
    public init?(json: Any) {
        guard let dict = json as? [String: Any], let enabled = parseBool(dict["enabled"]) else { return nil }
        self.init(enabled: enabled, placement: SubtitlePlacement(json: dict))
    }
}

public enum MeetingMiniVisibility {
    /// Shown only for a live meeting whose main window is away (minimized into the Dock or hidden), and only when
    /// Electron enabled it. Restoring the window or the meeting ending hides it.
    public static func shouldShow(enabled: Bool, mainWindowAway: Bool, snapshot: CaptionSnapshot) -> Bool {
        enabled && mainWindowAway && snapshot.meetingLive
    }
}

/// My microphone as the card shows it: the iOS mini window's three states (正在说话 / 已开麦 / 已闭麦) plus the
/// host's 全体禁言 (locked → 举手) and a pending hand.
public enum MeetingMiniMic: String, Equatable, Sendable, CaseIterable {
    case speaking, open, muted, locked, requested

    public static func from(_ microphone: MeetingMicrophone, speaking: Bool) -> MeetingMiniMic {
        switch microphone {
        case .on: return speaking ? .speaking : .open
        case .off: return .muted
        case .locked: return .locked
        case .requested: return .requested
        }
    }

    /// The state word under the code (Strings keys; iOS MEETING_MIC_STATE_LABEL wording).
    public var label: String {
        switch self {
        case .speaking: return "正在说话"
        case .open: return "已开麦"
        case .muted: return "已闭麦"
        case .locked: return "全体禁言中"
        case .requested: return "已举手"
        }
    }

    /// Tooltip / accessibility label of the microphone button (same words as the island's).
    public var help: String {
        switch self {
        case .speaking, .open: return "关闭麦克风"
        case .muted: return "打开麦克风"
        case .locked: return "全体禁言中，举手申请发言"
        case .requested: return "已举手，等待主持人同意"
        }
    }

    /// pause closes the microphone, resume opens it (the page turns it into 举手 under 全体禁言 and never bypasses
    /// the lock: desktopMeetingIslandCommand); nothing while the hand is up.
    public var action: IslandAction? {
        switch self {
        case .speaking, .open: return .pause
        case .muted, .locked: return .resume
        case .requested: return nil
        }
    }

    public var symbol: String {
        switch self {
        case .speaking, .open: return "mic.fill"
        case .muted: return "mic.slash.fill"
        case .locked: return "hand.raised"
        case .requested: return "hand.raised.fill"
        }
    }
}

/// 正在说话 is held a little after the last `speaking` snapshot, so the word does not flicker between syllables.
public struct MeetingMiniSpeech: Equatable, Sendable {
    public static let hold: TimeInterval = 1.0
    public private(set) var lastSpeakingAt: Date?

    public init() {}

    public mutating func observe(_ snapshot: CaptionSnapshot, now: Date) {
        if snapshot.speaking && snapshot.effectiveMicrophone == .on {
            lastSpeakingAt = now
        } else if snapshot.effectiveMicrophone != .on {
            lastSpeakingAt = nil
        }
    }

    public func isSpeaking(now: Date) -> Bool {
        guard let at = lastSpeakingAt else { return false }
        return now.timeIntervalSince(at) < Self.hold
    }
}

/// Everything the card draws, from the newest snapshot (nil outside a live meeting).
public struct MeetingMiniViewModel: Equatable, Sendable {
    public var code: String
    public var elapsed: String
    public var mic: MeetingMiniMic
    public var micLabel: String
    public var micHelp: String
    public var micAction: IslandAction?
    public var micEnabled: Bool { micAction != nil }
    /// Card tooltip / accessibility label (the whole card returns to the meeting).
    public var returnLabel: String
    public var leaveLabel: String
    public var leaveHelp: String

    public static func make(snapshot: CaptionSnapshot, receivedAt: Date, now: Date, speaking: Bool,
                            locale: UILocale = .zhHans) -> MeetingMiniViewModel? {
        guard snapshot.meetingLive, let microphone = snapshot.effectiveMicrophone else { return nil }
        let mic = MeetingMiniMic.from(microphone, speaking: speaking)
        let elapsed = CaptionPresentation.liveElapsedMs(snapshot, receivedAt: receivedAt, now: now)
        return MeetingMiniViewModel(
            code: snapshot.meetingCode ?? "",
            elapsed: CaptionPresentation.formatElapsed(ms: elapsed),
            mic: mic,
            micLabel: Strings.text(mic.label, locale),
            micHelp: Strings.text(mic.help, locale),
            micAction: mic.action,
            returnLabel: Strings.text("返回会议", locale),
            leaveLabel: Strings.text("离开", locale),
            leaveHelp: Strings.text("离开会议（会先在主窗口确认）", locale)
        )
    }
}

/// One display the card may sit on: CGDirectDisplayID and its visibleFrame (below the menu bar, above the Dock).
public struct MeetingMiniScreen: Equatable, Sendable {
    public var id: UInt32
    public var visibleFrame: CGRect

    public init(id: UInt32, visibleFrame: CGRect) {
        self.id = id
        self.visibleFrame = visibleFrame
    }
}

/// Geometry of the 240×88 card. Positions are the card's origin normalized within the room its visibleFrame leaves
/// (0…1, origin bottom-left), so a saved spot survives a resolution change and always stays fully on screen.
public enum MeetingMiniLayout {
    public static let size = CGSize(width: 240, height: 88)
    /// Gap to the visibleFrame's edges for the default top-right spot (clear of the notch island at the top
    /// centre and of the bottom subtitles).
    public static let margin: CGFloat = 16
    /// A press that moves less than this is a click (返回会议), not a drag.
    public static let dragThreshold: CGFloat = 4

    /// Top-right, just below the menu bar; top-left when the top island itself sits top-right (第22条 右上), so the
    /// two cards never stack on each other.
    public static func defaultOrigin(in visibleFrame: CGRect, islandPlacement: IslandPlacement? = nil) -> CGPoint {
        let x = islandPlacement == .topRight ? visibleFrame.minX + margin : visibleFrame.maxX - margin - size.width
        return clamp(CGPoint(x: x, y: visibleFrame.maxY - margin - size.height), in: visibleFrame)
    }

    /// Keeps the whole card inside the visibleFrame (a frame smaller than the card pins it to the top-left).
    public static func clamp(_ origin: CGPoint, in visibleFrame: CGRect) -> CGPoint {
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - size.width)
        let minY = min(visibleFrame.maxY - size.height, visibleFrame.minY)
        let maxY = visibleFrame.maxY - size.height
        return CGPoint(x: min(maxX, max(visibleFrame.minX, origin.x)), y: min(maxY, max(minY, origin.y)))
    }

    public static func position(for origin: CGPoint, in visibleFrame: CGRect) -> SubtitlePosition {
        let clamped = clamp(origin, in: visibleFrame)
        let roomX = visibleFrame.width - size.width
        let roomY = visibleFrame.height - size.height
        let x = roomX > 0 ? Double((clamped.x - visibleFrame.minX) / roomX) : 0
        let y = roomY > 0 ? Double((clamped.y - visibleFrame.minY) / roomY) : 1
        return SubtitlePosition(x: (x * 1000).rounded() / 1000, y: (y * 1000).rounded() / 1000)
    }

    public static func origin(for position: SubtitlePosition, in visibleFrame: CGRect) -> CGPoint {
        let roomX = max(0, visibleFrame.width - size.width)
        let roomY = max(0, visibleFrame.height - size.height)
        return clamp(CGPoint(x: visibleFrame.minX + CGFloat(position.x) * roomX,
                             y: visibleFrame.minY + CGFloat(position.y) * roomY), in: visibleFrame)
    }

    /// The display the card shows on: the one it was last dragged to (still connected), else the main window's
    /// (`preferredDisplayId`), else the first screen. Its saved position, else the default top-right spot.
    public static func frame(placement: SubtitlePlacement, preferredDisplayId: UInt32?,
                             screens: [MeetingMiniScreen],
                             islandPlacement: IslandPlacement? = nil) -> (displayId: UInt32, frame: CGRect)? {
        let screen = placement.lastDisplayId.flatMap { id in screens.first { $0.id == id } }
            ?? preferredDisplayId.flatMap { id in screens.first { $0.id == id } }
            ?? screens.first
        guard let screen else { return nil }
        let origin = placement.positions[screen.id].map { self.origin(for: $0, in: screen.visibleFrame) }
            ?? defaultOrigin(in: screen.visibleFrame, islandPlacement: islandPlacement)
        return (screen.id, CGRect(origin: origin, size: size))
    }

    /// The display a dragged card belongs to: the one under its centre, else the nearest one.
    public static func screen(for frame: CGRect, screens: [MeetingMiniScreen]) -> MeetingMiniScreen? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if let hit = screens.first(where: { $0.visibleFrame.contains(centre) }) { return hit }
        return screens.min { distance(centre, $0.visibleFrame) < distance(centre, $1.visibleFrame) }
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
