import Foundation

public enum CaptureSource: String, Sendable {
    case mic
    case system
    case dual

    /// Accepts the canonical names plus the Electron-side aliases
    /// ("microphone", "both") so either vocabulary works.
    public init?(wireName: String) {
        switch wireName {
        case "mic", "microphone": self = .mic
        case "system": self = .system
        case "dual", "both": self = .dual
        default: return nil
        }
    }
}

public enum ControlCommand: Equatable, Sendable {
    /// echoCancellation: capture the microphone through Apple Voice Processing I/O
    /// ("system AEC") instead of the raw AUHAL path (default false).
    case start(source: CaptureSource, inputDevice: String?, excludePids: [Int32], echoCancellation: Bool = false)
    case stop
    case listDevices
    /// Sets the sample rate of the following 0x03 chunks (sticky; default 24000).
    case play(sampleRate: Int, volume: Float?)
    case clearPlayback
    /// nil = follow the system default output.
    case setOutput(device: String?)
    case setVolume(Float)
    case ping
    /// `island.update`: latest captions snapshot for the overlay.
    case islandUpdate(CaptionSnapshot)
    /// `island.config`: overlay visibility / click-through / font scale / display.
    case islandConfig(IslandConfig)
    case islandExitFullscreen(displayId: UInt32, sessionId: String)
    /// `qr.scanScreens` (capability `qrScreen`, macOS 14+): one screenshot per display, QR codes decoded
    /// locally; `excludePids` are apps whose windows are left out of the capture (Luna's own window).
    case scanScreenQr(excludePids: [Int32])
    /// `terms.analyze` (capability `sessionTerms`, 会后确认): NLTagger over a finished session's source texts on this
    /// Mac; replies the personal / place / organization names of each row (SessionTermRows).
    case analyzeSessionTerms(rows: [SessionTermRequestRow])
}

public struct ControlRequest {
    public let command: ControlCommand
    /// Optional correlation id echoed back as {id, ok, ...}. Kept as raw JSON value.
    public let id: Any?
}

public struct ControlParseError: Error, Equatable {
    public let code: String
    public let message: String
}

public enum ControlParser {
    public static let defaultPlaybackSampleRate = 24_000

    public static func parse(_ payload: Data) throws -> ControlRequest {
        guard let object = try? JSONSerialization.jsonObject(with: payload),
              let dict = object as? [String: Any]
        else { throw ControlParseError(code: "bad_json", message: "control payload is not a JSON object") }
        let id = dict["id"]
        guard let cmd = dict["cmd"] as? String else {
            throw ControlParseError(code: "bad_command", message: "missing string field 'cmd'")
        }
        return ControlRequest(command: try command(cmd, dict), id: id)
    }

    private static func command(_ cmd: String, _ dict: [String: Any]) throws -> ControlCommand {
        switch cmd {
        case "start", "startCapture":
            let raw = dict["source"] as? String ?? "mic"
            guard let source = CaptureSource(wireName: raw) else {
                throw ControlParseError(code: "bad_command", message: "unknown source '\(raw)'")
            }
            let pids = (dict["excludePids"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
            return .start(source: source, inputDevice: nonEmpty(dict["inputDevice"]), excludePids: pids,
                          echoCancellation: (dict["echoCancellation"] as? NSNumber)?.boolValue == true)
        case "stop", "stopCapture":
            return .stop
        case "listDevices":
            return .listDevices
        case "play", "setPlaybackFormat":
            let rate = (dict["sampleRate"] as? NSNumber)?.intValue ?? defaultPlaybackSampleRate
            guard (8000 ... 192_000).contains(rate) else {
                throw ControlParseError(code: "bad_command", message: "sampleRate \(rate) out of range")
            }
            return .play(sampleRate: rate, volume: (dict["volume"] as? NSNumber)?.floatValue)
        case "clearPlayback":
            return .clearPlayback
        case "setOutput", "setOutputDevice":
            return .setOutput(device: nonEmpty(dict["device"] ?? dict["deviceId"]))
        case "setVolume":
            guard let volume = (dict["volume"] as? NSNumber)?.floatValue else {
                throw ControlParseError(code: "bad_command", message: "setVolume needs numeric 'volume'")
            }
            return .setVolume(volume)
        case "ping":
            return .ping
        case "island.update":
            guard let snapshot = dict["snapshot"] else {
                throw ControlParseError(code: "bad_command", message: "island.update needs object 'snapshot'")
            }
            return .islandUpdate(try CaptionSnapshot(json: snapshot))
        case "island.config":
            return .islandConfig(try IslandConfig(json: dict))
        case "island.exitFullscreen":
            guard let displayId = parseDisplayId(dict["displayId"]), let sessionId = dict["sessionId"] as? String, !sessionId.isEmpty else {
                throw ControlParseError(code: "bad_command", message: "island.exitFullscreen needs a displayId and sessionId")
            }
            return .islandExitFullscreen(displayId: displayId, sessionId: sessionId)
        case "qr.scanScreens":
            let pids = (dict["excludePids"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.int32Value }
            return .scanScreenQr(excludePids: pids)
        case "terms.analyze":
            return .analyzeSessionTerms(rows: try SessionTermRows.parse(dict["rows"]))
        default:
            throw ControlParseError(code: "unknown_command", message: "unknown cmd '\(cmd)'")
        }
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty, string != "default" else { return nil }
        return string
    }
}

/// Decoded QR texts handed back for `qr.scanScreens`: trimmed, control characters removed, de-duplicated in
/// screen order, at most `limit` (each ≤ `maxCharacters`, longer ones are not invitations and are dropped).
public enum ScreenQRPayloads {
    public static let limit = 8
    public static let maxCharacters = 2048

    public static func normalize(_ raw: [String]) -> [String] {
        var out: [String] = []
        for item in raw {
            let cleaned = String(String.UnicodeScalarView(item.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned.count <= maxCharacters, !out.contains(cleaned) else { continue }
            out.append(cleaned)
            if out.count >= limit { break }
        }
        return out
    }
}

/// `ready.capabilities` names (PROTOCOL.md § Events). HelperSession advertises a name only once the
/// behaviour behind it ships; Electron gates every newer `island.config` field on it.
public enum HelperCapability {
    public static let island = "island"
    public static let subtitles = "subtitles"
    public static let subtitleStyle = "subtitleStyle"
    public static let echoCancellation = "echoCancellation"
    public static let qrScreen = "qrScreen"
    /// #9: `island.config.previewHold` keeps a sample on the island and/or the bottom subtitles.
    public static let captionPreviewHold = "captionPreviewHold"
    /// #10: `island.config.subtitles.opacity` and the `subtitlesOpacityChanged` action (◐).
    public static let subtitleOpacity = "subtitleOpacity"
    /// D8: `island.config.pinned` and the `pin` / `unpin` actions (pin button; click-only opening).
    public static let islandPin = "islandPin"
    /// D7: `island.config.width` and the `islandWidthChanged` action.
    public static let islandWidth = "islandWidth"
    /// #10 方案 7: `island.config.subtitles.moveHint`, the one-time 「拖这里可以移动字幕」 hint and the
    /// `subtitlesMoveHintSeen` action; the drag also shows a centre guide line when a drop would snap.
    public static let subtitleMoveHint = "subtitleMoveHint"
    /// 第10条: `island.config.captionsOff` hides every caption surface; ✕ on the bottom subtitles (surface
    /// `subtitles`) turns the captions off instead of switching to the island.
    public static let captionsOff = "captionsOff"
    /// 第11条: while the bottom subtitles are locked, hovering the text shows a small 解锁 capsule; clicking it
    /// unlocks them and sends `subtitlesLockChanged` with `locked:false`.
    public static let subtitleHoverUnlock = "subtitleHoverUnlock"
    /// Screen-size adaptation: the bottom subtitles' 100 % font size follows the screen (30 pt up to 900 pt
    /// high, up to 38 pt on 1440 pt high screens), the column is capped in ems, corner presets pin the column
    /// to the screen edge and top / bottom / side positions are saved as edge sentinels.
    public static let subtitleAutoSize = "subtitleAutoSize"
    /// N5 (第8条 follow-up): `island.config.subtitles.bilingualHold` sets how long the previous translation stays
    /// up in bilingual mode (bottom subtitles and the island strip; 0.5…8 s, default 2.5 s).
    public static let bilingualHold = "bilingualHold"
    /// N10: a plain click on the bottom subtitles' text sends `subtitlesClicked`, and `island.config.mainWindowAway`
    /// turns a tap on the closed island into `openMain` (返回会议) while the main window sits in the Dock.
    public static let captionTapReturn = "captionTapReturn"
    /// 第21条: `island.config.meetingMini` shows the meeting mini window (code, live dot + elapsed time, 开 / 闭麦,
    /// 返回会议, 离开) while the main window is away during a live meeting; `island.update.snapshot` carries
    /// `meetingCode` / `speaking`, and a drag ends with `meetingMiniMoved`.
    public static let meetingMini = "meetingMini"
    /// 第19条: `island.config.autoHide` keeps the island hidden (alpha 0, click-through, monitors alive) until the
    /// pointer rests on the notch / centre pill, and the island menu's 自动隐藏（悬停显示） sends
    /// `islandAutoHideChanged`. 窄 also narrows the opened panel and uses a compact closed header.
    public static let islandAutoHide = "islandAutoHide"
    /// 第22条: `island.config.placement` (顶部居中 / 左上 / 右上: a corner island is a rounded card below the menu bar)
    /// and the island menu's 悬浮窗位置, which sends `islandPlacementChanged`.
    public static let islandPlacement = "islandPlacement"
    /// 第22条 M17: `island.config.screen` (跟随主屏 `"main"` or a display's CGDisplay UUID) picks the island's display,
    /// and the helper reports the connected displays in a `displays` event (after `ready` and on every change).
    public static let islandScreen = "islandScreen"
    /// 多语言字幕: `island.update` rows may carry `translations` (the primary translation first, then up to 2 extra
    /// languages, each with the page's short label). The island strip and cards stack one line per language with its
    /// label; the bottom subtitles add the extras under the primary at 0.73 × its size.
    public static let captionLanguages = "captionLanguages"
    /// 会后确认 (batch 2 F2): `terms.analyze` tags personal, place and organization names in finished source texts
    /// with NLTagger on this Mac and replies them per row (with their category and, for Chinese names, pinyin).
    public static let sessionTerms = "sessionTerms"
    /// Mac 多屏字幕: `island.config.subtitles.screens` (`"all"` or CGDisplay UUIDs) shows a copy of the bottom subtitles
    /// on each chosen display, each at its own saved position; the hover bar works on every copy and its actions apply
    /// to all of them. Without the field the helper shows one copy as before.
    public static let subtitleScreens = "subtitleScreens"
    public static let captionEqualTranslationSize = "captionEqualTranslationSize"
    public static let captionLineScales = "captionLineScales"
    public static let captionExtraMaxLines = "captionExtraMaxLines"
    public static let captionTextColor = "captionTextColor"
    public static let subtitleBackdropSizing = "subtitleBackdropSizing"
    public static let subtitleScreenLanguages = "subtitleScreenLanguages"
    public static let subtitleScreenFullscreen = "subtitleScreenFullscreen"
    /// 第29条: `island.config.appMenu` shows ⚙ on the opened island (next to 📌 and ⋯); a click sends `showAppMenu`
    /// with the pointer, and Electron pops its app menu (the tray menu) there.
    public static let islandAppMenu = "islandAppMenu"
}

/// Helper-originated events that are not replies (PROTOCOL.md § Events).
public enum HelperEventMessage {
    /// #2: macOS asked the helper to terminate (logout, 退出并重新打开 after a TCC change, `tell … to quit`).
    /// Sent once from `applicationShouldTerminate` before replying `.terminateNow`; Electron then quits
    /// the whole app instead of treating the following exit as a crash.
    public static let systemQuitName = "systemQuit"
    public static var systemQuit: [String: Any] { ["event": systemQuitName] }

    /// `systemQuit` with the Apple Event's quit reason (`logout` / `restart` / `shutdown`): Electron never
    /// relaunches for those (only 「退出并重新打开」, which arrives without a reason, may relaunch).
    public static func systemQuit(reason: String?) -> [String: Any] {
        guard let reason else { return systemQuit }
        return ["event": systemQuitName, "reason": reason]
    }

    /// `kAEQuitReason` (four-char code `why?`) → the reason sent with `systemQuit`; nil for a plain quit.
    public static func systemQuitReason(fourCharCode code: UInt32?) -> String? {
        switch code.map(fourCharString) {
        case "logo"?, "rlgo"?: return "logout"          // kAELogOut, kAEReallyLogOut
        case "rrst"?, "rest"?: return "restart"         // kAEShowRestartDialog, kAERestart
        case "rsdn"?, "shut"?: return "shutdown"        // kAEShowShutdownDialog, kAEShutDown
        default: return nil
        }
    }

    public static func fourCharCode(_ text: String) -> UInt32 {
        text.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    static func fourCharString(_ code: UInt32) -> String {
        let bytes = [UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff), UInt8((code >> 8) & 0xff), UInt8(code & 0xff)]
        return String(decoding: bytes, as: UTF8.self)
    }

    /// #4: the main-thread watchdog is about to abort() (sent and flushed, bounded, first). Electron classifies
    /// the following exit as a watchdog restart only with this event (or SIGABRT plus the abort log line),
    /// so an unrelated SIGABRT (an uncaught NSException) stays a plain crash.
    public static let watchdogAbortName = "watchdogAbort"
    public static func watchdogAbort(stalledSeconds: Int) -> [String: Any] {
        ["event": watchdogAbortName, "stalledSeconds": stalledSeconds]
    }
}
