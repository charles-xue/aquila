// N10 (capability `captionTapReturn`): 主窗口收进程序坞，只留悬浮字幕；点悬浮字幕或程序坞图标回到会议.
// A plain click on the bottom subtitles' text is reported as `subtitlesClicked` (Electron restores the main
// window only while it is minimized / hidden during a live session). A drag never counts as a click.

import CoreGraphics
import Foundation

/// Click-vs-drag on the bottom subtitles' text, fed by the mouse monitors (screen points, monotonic times).
/// The text stays click-through: the tracker only watches the press that lands on it.
public struct SubtitleClickTracker: Equatable, Sendable {
    /// Farther than this between press and release (or at any point of the press) is a drag, not a click.
    public static let maxTravel: CGFloat = 4
    /// A press held longer than this is not a click (a slow press-and-hold, the start of a selection).
    public static let maxDuration: TimeInterval = 0.5

    private(set) public var press: (point: CGPoint, at: Date)?

    public init() {}

    /// A left press. `onText`: it landed on the caption text (not on the hover bar, not while locked or dragging).
    public mutating func down(at point: CGPoint, time: Date, onText: Bool) {
        press = onText ? (point, time) : nil
    }

    /// The pointer moved with the button down: past `maxTravel` the press is a drag and can no longer click.
    public mutating func dragged(to point: CGPoint) {
        guard let start = press?.point, Self.distance(start, point) > Self.maxTravel else { return }
        press = nil
    }

    /// Something else took the press (the panel's own drag began, the subtitles locked or hid).
    public mutating func cancel() { press = nil }

    /// The release: true = a click on the text (short, still). Always ends the press.
    public mutating func up(at point: CGPoint, time: Date) -> Bool {
        guard let start = press else { return false }
        press = nil
        let elapsed = time.timeIntervalSince(start.at)
        return elapsed >= 0 && elapsed <= Self.maxDuration && Self.distance(start.point, point) <= Self.maxTravel
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.press?.point == rhs.press?.point && lhs.press?.at == rhs.press?.at
    }
}

/// What a tap on the closed island does (D8 click-to-expand, N10 return to the meeting).
public enum IslandTapOutcome: Equatable, Sendable {
    /// D8: open the island (the normal case).
    case open
    /// N10: the main window is in the Dock / hidden during a live session (`island.config.mainWindowAway`):
    /// one tap brings the meeting back (`openMain`, the same path as 返回会议) instead of opening the island.
    case returnToMeeting
    /// Already open, or click-through: nothing.
    case none

    public static func forTap(isOpen: Bool, clickThrough: Bool, mainWindowAway: Bool) -> IslandTapOutcome {
        if isOpen || clickThrough { return .none }
        return mainWindowAway ? .returnToMeeting : .open
    }
}
