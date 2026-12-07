import Foundation

enum AppLanguage: String, CaseIterable {
    case zh = "zh"
    case en = "en"

    var displayName: String {
        switch self {
        case .zh: return "简体中文"
        case .en: return "English"
        }
    }
}

enum L10n {
    static var language: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: SettingsKey.appLanguage) ?? AppLanguage.zh.rawValue
        return AppLanguage(rawValue: raw) ?? .zh
    }

    static var isZh: Bool { language == .zh }

    static var appName: String {
        isZh ? "息目" : AppConstants.appName
    }

    // MARK: - Menu Bar Text

    static func menuBarBreak(_ time: String) -> String {
        isZh ? "休息 \(time)" : "Break \(time)"
    }

    static func menuBarMeeting(_ time: String) -> String {
        isZh ? "会议 \(time)" : "Meeting \(time)"
    }

    static var menuBarMeetingPending: String {
        isZh ? "会议中" : "Meeting"
    }

    static var menuBarIdle: String {
        isZh ? "闲置" : "Idle"
    }

    static func menuBarPaused(_ time: String) -> String {
        isZh ? "暂停 \(time)" : "Paused \(time)"
    }

    // MARK: - Status Text

    static func statusNextBreak(_ time: String) -> String {
        isZh ? "距离下次休息 \(time)" : "Next break in \(time)"
    }

    static var statusInMeeting: String {
        isZh ? "会议中" : "In meeting"
    }

    static var statusOnBreak: String {
        isZh ? "休息中" : "On a break"
    }

    static func statusPausedMeeting(_ source: String?) -> String {
        if let source {
            return isZh ? "已暂停 — \(source)" : "Paused — \(source)"
        }
        return isZh ? "已暂停 — 会议中" : "Paused — Meeting"
    }

    static func statusBreakPending(_ source: String?) -> String {
        if let source {
            return isZh ? "\(source) — 等待休息" : "\(source) — Break pending"
        }
        return isZh ? "会议中 — 等待休息" : "In meeting — Break pending"
    }

    static var statusPausedIdle: String {
        isZh ? "已暂停 — 闲置中" : "Paused — Idle"
    }

    static var statusPaused: String {
        isZh ? "已暂停" : "Paused"
    }

    // MARK: - Menu Items

    static var pauseTimer: String { isZh ? "暂停计时" : "Pause Timer" }
    static var resumeTimer: String { isZh ? "继续计时" : "Resume Timer" }
    static var restartTimer: String { isZh ? "重新计时" : "Restart Timer" }
    static var takeBreakNow: String { isZh ? "立刻休息" : "Take Break Now" }

    static var workInterval: String { isZh ? "工作时长" : "Work Interval" }
    static var breakDuration: String { isZh ? "休息时长" : "Break Duration" }
    static var timelineRange: String { isZh ? "时间轴时段" : "Timeline Range" }
    static var timelineStartTime: String { isZh ? "开始时间" : "Start Time" }
    static var timelineEndTime: String { isZh ? "结束时间" : "End Time" }
    static var timelineStartAuto: String { isZh ? "自动（今日首次使用）" : "Auto (First Active Today)" }
    static var timelineTitle: String { isZh ? "今日时间轴" : "Today's Timeline" }
    static var timelineAutoBadge: String { isZh ? "自动" : "Auto" }
    static func timelineBreakCount(_ count: Int) -> String {
        isZh ? "\(count)次" : "\(count)"
    }
    static func formatHour(_ hour: Int) -> String {
        String(format: "%02d:00", hour)
    }
    static var advancedSettings: String { isZh ? "高级设置" : "Advanced Settings" }
    static var idleThreshold: String { isZh ? "闲置判定阈值" : "Idle Threshold" }
    static var idleThresholdAuto: String { isZh ? "自动 (1 分钟 + 休息时长)" : "Auto (1 min + Break)" }

    static func formatMinutes(_ minutes: Int) -> String {
        isZh ? "\(minutes) 分钟" : "\(minutes) min"
    }

    static func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return isZh ? "\(seconds) 秒" : "\(seconds) sec"
        } else {
            return isZh ? "\(seconds / 60) 分钟" : "\(seconds / 60) min"
        }
    }

    static var pauseDuringMeetings: String { isZh ? "会议期间暂停" : "Pause During Meetings" }
    static var pauseWhenIdle: String { isZh ? "闲置时暂停" : "Pause When Idle" }
    static var addIdleTimeInsteadOfReset: String { isZh ? "闲置叠加恢复（不直接重置）" : "Add Idle Time Instead of Reset" }
    static var allowSkipBreak: String { isZh ? "允许跳过休息" : "Allow Skip Break" }
    static var muteSounds: String { isZh ? "静音提示音" : "Mute Sounds" }
    static var openLogFile: String { isZh ? "打开日志文件..." : "Open Log File..." }
    static var hideMenuBarTimer: String { isZh ? "隐藏菜单栏倒计时" : "Hide Timer in Menu Bar" }
    static var launchAtLogin: String { isZh ? "开机自启动" : "Launch at Login" }
    static var languageMenu: String { isZh ? "语言 (Language)" : "Language (语言)" }

    static var aboutApp: String { isZh ? "关于 \(appName)" : "About \(appName)" }
    static var quitApp: String { isZh ? "退出 \(appName)" : "Quit \(appName)" }

    // MARK: - Break Overlay

    static var breakTitle: String { isZh ? "放松休息，喝口水" : "Time to Rest & Hydrate" }
    static var breakSubtitle: String {
        isZh ? "移开视线远眺，喝口温水，舒展一下身体" : "Look away from the screen, take a sip of water, and stretch"
    }
    static var skip: String { isZh ? "跳过" : "Skip" }

    // MARK: - About Window

    static var checkForUpdates: String { isZh ? "检查更新" : "Check for Updates" }
    static var checkingForUpdates: String { isZh ? "正在检查更新..." : "Checking for updates..." }
    static var maintainedBy: String { isZh ? "维护与发布" : "Maintained by" }
    static var githubRepoLabel: String { isZh ? "GitHub 仓库" : "GitHub Repository" }
    static var basedOn: String { isZh ? "基于原项目" : "Based on" }
    static var iconsBy: String { isZh ? "图标来源" : "Icons by" }
    static var upToDateTitle: String { isZh ? "当前已是最新版本！" : "You have the latest available version!" }
    static var updateCheckFailedTitle: String { isZh ? "检查更新失败" : "Failed to check for updates" }
    static var updateFailedTitle: String { isZh ? "更新失败" : "Update failed" }
    static var updateAvailableTitle: String { isZh ? "发现新版本" : "Update Available" }
    static var okButton: String { isZh ? "好" : "OK" }
}
