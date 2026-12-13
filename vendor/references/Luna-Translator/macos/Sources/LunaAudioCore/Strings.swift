import Foundation

// Fixed labels of the captions island and the bottom subtitles in the interface
// language Electron sends with island.config (`locale`, PROTOCOL.md § Island).
// Keys are the Simplified-Chinese source strings (what the helper showed before),
// rows are [繁體中文, English, 日本語, 한국어]; a key without a row shows the source.
// Wording follows the apps / Web dictionary (packages/core/src/i18n) and the shell
// (desktop/app/src/i18n.ts): desktop/app/test/i18n.test.ts parses this table and
// fails when a key both sides have is translated differently. Keep one row per line.
// Caption text, speaker names and other user content never pass through here.

/// Interface language of the helper's fixed labels. A missing or unknown wire value keeps the
/// current one; a helper that never receives one stays on 简体中文 (older shells).
public enum UILocale: String, Equatable, Sendable, CaseIterable {
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en, ja, ko

    /// The table column (nil = the Simplified-Chinese source).
    var column: Int? {
        switch self {
        case .zhHans: return nil
        case .zhHant: return 0
        case .en: return 1
        case .ja: return 2
        case .ko: return 3
        }
    }
}

public enum Strings {
    /// `source` in `locale`; unknown keys show the source.
    public static func text(_ source: String, _ locale: UILocale) -> String {
        guard let column = locale.column, let row = table[source], row.count == 4 else { return source }
        return row[column]
    }

    /// text() with {0}, {1}, … replaced by `values`.
    public static func format(_ source: String, _ locale: UILocale, _ values: String...) -> String {
        var result = text(source, locale)
        for (index, value) in values.enumerated() {
            result = result.replacingOccurrences(of: "{\(index)}", with: value)
        }
        return result
    }

    public static var keys: [String] { Array(table.keys) }

    static let table: [String: [String]] = [
        // Caption cards and the strip
        "电脑声音": ["電腦聲音", "Computer audio", "パソコンの音声", "컴퓨터 오디오"],
        "麦克风": ["麥克風", "Microphone", "マイク", "마이크"],
        "翻译中…": ["翻譯中…", "Translating…", "翻訳中…", "번역 중…"],
        "正在聆听…": ["正在聆聽…", "Listening…", "聞き取り中…", "듣는 중…"],
        "开始同传后，字幕会显示在这里": ["開始同傳後，字幕會顯示在這裡", "Captions appear here once interpreting starts", "同時通訳を開始すると、ここに字幕が表示されます", "동시통역을 시작하면 여기에 자막이 표시됩니다"],
        "重点关注": ["重點關注", "Highlight", "ハイライト", "강조"],
        "取消重点关注": ["取消重點關注", "Remove highlight", "ハイライトを解除", "강조 해제"],
        // Status
        "未开始": ["未開始", "Not started", "未開始", "시작 전"],
        "连接中": ["連線中", "Connecting", "接続中", "연결 중"],
        "同传中": ["同傳中", "Interpreting", "同時通訳中", "동시통역 중"],
        "已暂停": ["已暫停", "Paused", "一時停止中", "일시정지됨"],
        "处理中": ["處理中", "In progress", "処理中", "처리 중"],
        "已结束": ["已結束", "Ended", "終了", "종료됨"],
        "出错了": ["出錯了", "Error", "エラー", "오류"],
        "会议中": ["會議中", "In a meeting", "会議中", "회의 중"],
        // 原文 / 译文 / 双语
        "原文": ["原文", "Original", "原文", "원문"],
        "译文": ["譯文", "Translation", "翻訳", "번역"],
        "双语": ["雙語", "Bilingual", "2言語", "이중 언어"],
        // Island controls
        "暂停": ["暫停", "Pause", "一時停止", "일시정지"],
        "继续": ["繼續", "Continue", "続ける", "계속"],
        "结束": ["結束", "End", "終了", "종료"],
        "确认结束": ["確認結束", "Confirm end", "終了を確認", "종료 확인"],
        "译音": ["譯音", "Translated audio", "訳音声", "번역 음성"],
        "译音已开启": ["譯音已開啟", "Translated audio on", "訳音声オン", "번역 음성 켜짐"],
        "译音已关闭": ["譯音已關閉", "Translated audio off", "訳音声オフ", "번역 음성 꺼짐"],
        "关闭译音播放": ["關閉譯音播放", "Turn off translated audio", "訳音声の再生をオフ", "번역 음성 재생 끄기"],
        "开启译音播放（请佩戴耳机）": ["開啟譯音播放（請佩戴耳機）", "Turn on translated audio (use headphones)", "訳音声の再生をオン（イヤホンを使用してください）", "번역 음성 재생 켜기(이어폰 착용 권장)"],
        "打开主窗口": ["打開主視窗", "Open main window", "メインウインドウを開く", "메인 윈도우 열기"],
        "退出全屏字幕": ["退出全屏字幕", "Exit full-screen captions", "全画面字幕を終了", "전체 화면 자막 종료"],
        "离开会议": ["離開會議", "Leave meeting", "会議を退出", "회의 나가기"],
        "离开会议（会先在主窗口确认）": ["離開會議（會先在主視窗確認）", "Leave meeting (confirm in the main window)", "会議を退出（メインウインドウで確認します）", "회의 나가기(메인 윈도우에서 확인)"],
        "返回会议": ["返回會議", "Return to meeting", "会議に戻る", "회의로 돌아가기"],
        // Meeting microphone
        "已开麦": ["已開麥", "Microphone on", "マイクオン", "마이크 켜짐"],
        "已闭麦": ["已閉麥", "Microphone off", "マイクオフ", "마이크 꺼짐"],
        "全体禁言中": ["全體禁言中", "Speaking locked", "全員発言禁止中", "전체 발언 금지 중"],
        "已举手": ["已舉手", "Hand raised", "挙手中", "손 든 상태"],
        "关麦": ["關麥", "Mic off", "マイクオフ", "마이크 끄기"],
        "开麦": ["開麥", "Mic on", "マイクオン", "마이크 켜기"],
        "举手": ["舉手", "Raise hand", "挙手", "손 들기"],
        "关闭麦克风": ["關閉麥克風", "Turn off microphone", "マイクをオフ", "마이크 끄기"],
        "打开麦克风": ["打開麥克風", "Turn microphone on", "マイクをオン", "마이크 켜기"],
        "全体禁言中，举手申请发言": ["全體禁言中，舉手申請發言", "Speaking is locked. Raise your hand to ask to speak.", "全員発言禁止中です。挙手して発言を申請できます", "전체 발언 금지 중입니다. 손을 들어 발언을 요청하세요"],
        "已举手，等待主持人同意": ["已舉手，等待主持人同意", "Hand raised, waiting for the host", "挙手済み、主催者の承認待ち", "손을 들었습니다. 호스트 승인 대기 중"],
        // 第21条 会议小窗 (meeting mini window)
        "正在说话": ["正在說話", "Speaking", "発言中", "말하는 중"],
        "离开": ["離開", "Leave", "退出", "나가기"],
        "会议小窗": ["會議小窗", "Meeting mini window", "会議ミニウインドウ", "회의 미니 창"],
        "麦克风：{0}": ["麥克風：{0}", "Microphone: {0}", "マイク：{0}", "마이크: {0}"],
        "{0}，{1}": ["{0}，{1}", "{0}, {1}", "{0}、{1}", "{0}, {1}"],
        // Bottom subtitles
        "底部字幕会显示在这里": ["底部字幕會顯示在這裡", "Bottom captions will appear here", "下部字幕はここに表示されます", "하단 자막이 여기에 표시됩니다"],
        "已锁定，鼠标移到字幕上可解锁": ["已鎖定，滑鼠移到字幕上可解鎖", "Locked. Hover over the captions to unlock", "ロックしました。字幕にマウスを重ねると解除できます", "잠겼습니다. 자막 위에 마우스를 올리면 해제할 수 있습니다"],
        "解锁": ["解鎖", "Unlock", "ロック解除", "잠금 해제"],
        "再点一次结束": ["再點一次結束", "Click again to end", "もう一度クリックで終了", "한 번 더 클릭하면 종료"],
        "拖动调整位置，双击复位": ["拖曳調整位置，按兩下復位", "Drag to move, double-click to reset", "ドラッグで移動、ダブルクリックで元に戻す", "드래그하여 이동, 두 번 클릭하여 초기화"],
        "缩小字号": ["縮小字級", "Smaller text", "文字を小さく", "글자 작게"],
        "放大字号": ["放大字級", "Larger text", "文字を大きく", "글자 크게"],
        "半透明背景": ["半透明背景", "Translucent background", "半透明の背景", "반투명 배경"],
        "背景": ["背景", "Backdrop", "背景", "배경"],
        "字幕对齐：{0}": ["字幕對齊：{0}", "Caption alignment: {0}", "字幕の配置：{0}", "자막 정렬: {0}"],
        "左对齐": ["靠左對齊", "Left", "左揃え", "왼쪽 정렬"],
        "居中": ["置中", "Center", "中央揃え", "가운데 정렬"],
        "右对齐": ["靠右對齊", "Right", "右揃え", "오른쪽 정렬"],
        "锁定位置，不再显示控制条": ["鎖定位置，不再顯示控制列", "Lock position and hide this bar", "位置をロックしてバーを非表示", "위치를 잠그고 이 막대 숨기기"],
        "关闭底部字幕": ["關閉底部字幕", "Close bottom captions", "下部字幕を閉じる", "하단 자막 닫기"],
        "移动": ["移動", "Move", "移動", "이동"],
        "拖这里可以移动字幕": ["拖這裡可以移動字幕", "Drag here to move the captions", "ここをドラッグして字幕を移動", "여기를 드래그하여 자막 이동"],
        "字幕透明度：{0}": ["字幕透明度：{0}", "Caption opacity: {0}", "字幕の不透明度：{0}", "자막 불투명도: {0}"],
        // Island menu and pin (#6 / D7 / D8), preview hold (#9)
        "顶部字幕会显示在这里": ["頂部字幕會顯示在這裡", "Top captions will appear here", "上部字幕はここに表示されます", "상단 자막이 여기에 표시됩니다"],
        "隐藏顶部悬浮窗": ["隱藏頂部懸浮窗", "Hide top floating captions", "上部のフローティング字幕を隠す", "상단 플로팅 자막 가리기"],
        "改用底部字幕": ["改用底部字幕", "Use bottom captions instead", "下部字幕に切り替える", "하단 자막으로 전환"],
        // 第19条: the island hides until the pointer rests on the notch.
        "自动隐藏（悬停显示）": ["自動隱藏（懸停顯示）", "Auto-hide (show on hover)", "自動的に隠す（ホバーで表示）", "자동 숨기기(마우스를 올리면 표시)"],
        "固定展开": ["固定展開", "Keep open", "開いたまま固定", "펼친 상태로 고정"],
        "取消固定": ["取消固定", "Unpin", "固定を解除", "고정 해제"],
        "悬浮窗宽度": ["懸浮窗寬度", "Floating captions width", "フローティング字幕の幅", "플로팅 자막 너비"],
        "窄": ["窄", "Narrow", "狭い", "좁게"],
        "标准": ["標準", "Standard", "標準", "보통"],
        "宽": ["寬", "Wide", "広い", "넓게"],
        // 第22条: where the island sits (the settings page / tray say 顶部悬浮窗位置 with the same three names).
        "悬浮窗位置": ["懸浮窗位置", "Floating captions position", "フローティング字幕の位置", "플로팅 자막 위치"],
        "顶部居中": ["頂部置中", "Top center", "上部中央", "상단 가운데"],
        "左上": ["左上", "Top left", "左上", "왼쪽 위"],
        "右上": ["右上", "Top right", "右上", "오른쪽 위"],
        "更多": ["更多", "More", "その他", "더 보기"],
        // 第29条: ⚙ on the opened island (the app menu).
        "设置": ["設定", "Settings", "設定", "설정"],
    ]
}
