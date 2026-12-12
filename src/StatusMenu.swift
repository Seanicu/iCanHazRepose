import AppKit
import ServiceManagement
import SwiftUI

/// Only the disclosure needs a custom view. A normal menu action ends menu tracking.
@MainActor
private final class DisclosureRow: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        let highlighted = enclosingMenuItem?.isHighlighted == true
        if highlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 5, yRadius: 5).fill()
        }
        let color: NSColor = highlighted ? .selectedMenuItemTextColor : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: color]
        let size = title.size(withAttributes: attributes)
        title.draw(at: NSPoint(x: 35, y: (bounds.height - size.height) / 2), withAttributes: attributes)
        let chevron = NSBezierPath()
        let x = 35 + size.width + 8
        let y = bounds.midY
        let offset: CGFloat = (state == .on) == isFlipped ? -2 : 2
        chevron.move(to: NSPoint(x: x, y: y - offset))
        chevron.line(to: NSPoint(x: x + 4, y: y + offset))
        chevron.line(to: NSPoint(x: x + 8, y: y - offset))
        chevron.lineJoinStyle = .round
        chevron.lineCapStyle = .round
        chevron.lineWidth = 1.4
        color.setStroke()
        chevron.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        // A view-backed row can change menu item visibility without closing the menu.
        sendAction(action, to: target)
    }
}

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let timer: TimerManager
    private let about: () -> Void
    private let openLog: () -> Void
    private let quit: () -> Void
    private let defaults = UserDefaults.standard
    private let status = NSMenuItem()
    private let timeline: NSHostingView<TimelineMenuView>
    private let disclosure = DisclosureRow(frame: NSRect(x: 0, y: 0, width: 236, height: 23))
    private let history = NSMenu()
    private var pause: NSMenuItem!
    private var rest: NSMenuItem!
    private var extend: NSMenuItem!
    private var login: NSMenuItem!
    private var settings: [NSMenuItem] = []
    private var flags: [String: NSMenuItem] = [:]
    private var choices: [String: NSMenu] = [:]
    private var expanded = false
    private(set) var isOpen = false

    init(timer: TimerManager, about: @escaping () -> Void, openLog: @escaping () -> Void, quit: @escaping () -> Void) {
        self.timer = timer
        self.about = about
        self.openLog = openLog
        self.quit = quit
        timeline = NSHostingView(rootView: Self.snapshot(timer.activityTracker))
        super.init()
        menu.minimumWidth = 256
        menu.delegate = self
        menu.autoenablesItems = false
        history.delegate = self
        history.autoenablesItems = false
        disclosure.isBordered = false
        disclosure.autoresizingMask = [.width]
        disclosure.target = self
        disclosure.action = #selector(toggleSettings)
        build()
    }

    @discardableResult
    private func item(_ title: String, _ action: Selector? = nil, key: String = "", in parent: NSMenu? = nil) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        (parent ?? menu).addItem(row)
        return row
    }

    private func values(_ title: String, _ key: String, _ options: [Int], _ label: (Int) -> String) {
        let submenu = NSMenu()
        choices[key] = submenu
        for value in options {
            let row = item(label(value), #selector(selectValue(_:)), in: submenu)
            row.tag = value
            row.representedObject = key
        }
        item(title).submenu = submenu
    }

    private func flag(_ title: String, _ key: String) {
        let row = item(title, #selector(toggleFlag(_:)))
        row.representedObject = key
        flags[key] = row
    }

    private func build() {
        history.supermenu?.items.first(where: { $0.submenu === history })?.submenu = nil
        menu.removeAllItems()
        history.removeAllItems()
        flags.removeAll()
        choices.removeAll()
        // Keep AppKit’s native checkmark gutter even while all checked rows are hidden.
        status.offStateImage = NSImage(size: status.onStateImage?.size ?? NSSize(width: 13, height: 13))
        status.isEnabled = false
        menu.addItem(status)
        timeline.frame.size = NSSize(width: 236, height: timeline.fittingSize.height + 8)
        timeline.autoresizingMask = [.width]
        item("").view = timeline
        menu.addItem(.separator())
        extend = item(L10n.isZh ? "再推迟 3 分钟" : "Add 3 minutes", #selector(extendDelay))
        pause = item(L10n.pauseTimer, #selector(togglePause), key: "p")
        item(L10n.restartTimer, #selector(restart), key: "r")
        rest = item(L10n.takeBreakNow, #selector(takeBreak), key: "b")
        history.addItem(withTitle: "…", action: nil, keyEquivalent: "")
        item(L10n.isZh ? "过去 7 天" : "Past 7 days").submenu = history
        menu.addItem(.separator())

        disclosure.title = L10n.isZh ? "设置" : "Settings"
        item(disclosure.title, #selector(toggleSettings)).view = disclosure
        let start = menu.items.count
        #if DEBUG
        let work = [1, 5, 10, 15, 20, 25, 30, 45, 60, 90]
        let breaks = [10, 20, 30, 60, 120, 300, 600]
        #else
        let work = [5, 10, 15, 20, 25, 30, 45, 60, 90]
        let breaks = [20, 30, 60, 120, 300, 600]
        #endif
        values(L10n.workInterval, SettingsKey.workDurationMinutes, work, L10n.formatMinutes)
        values(L10n.breakDuration, SettingsKey.breakDurationSeconds, breaks, L10n.formatDuration)
        values(L10n.isZh ? "时间轴起点" : "Timeline start", SettingsKey.timelineStartHour, Array(-1...23)) {
            $0 == -1 ? L10n.timelineStartAuto : L10n.formatHour($0)
        }
        values(L10n.isZh ? "时间轴终点" : "Timeline end", SettingsKey.timelineEndHour, Array(1...24), L10n.formatHour)
        values(L10n.idleThreshold, SettingsKey.idleThresholdSeconds, [0, 30, 60, 120, 180, 300, 600]) {
            $0 == 0 ? L10n.idleThresholdAuto : L10n.formatDuration($0)
        }
        menu.addItem(.separator())
        flag(L10n.isZh ? "会议期间延后提醒" : "Delay during meetings", SettingsKey.pauseDuringMeetings)
        flags[SettingsKey.pauseDuringMeetings]?.toolTip = L10n.pauseDuringMeetings
        flag(L10n.pauseWhenIdle, SettingsKey.pauseWhenIdle)
        flag(L10n.isZh ? "闲置时间叠加恢复" : "Add idle time", SettingsKey.addIdleTimeInsteadOfReset)
        flag(L10n.allowSkipBreak, SettingsKey.allowSkipBreak)
        flag(L10n.muteSounds, SettingsKey.muteSounds)
        flag(L10n.hideMenuBarTimer, SettingsKey.hideMenuBarTimer)
        login = item(L10n.launchAtLogin, #selector(toggleLogin))
        let languages = NSMenu()
        for language in AppLanguage.allCases {
            let row = item(language.displayName, #selector(selectLanguage(_:)), in: languages)
            row.representedObject = language.rawValue
            row.state = language == L10n.language ? .on : .off
        }
        item(L10n.languageMenu).submenu = languages
        item(L10n.openLogFile, #selector(showLog))
        settings = Array(menu.items.dropFirst(start))
        menu.addItem(.separator())
        item(L10n.aboutApp, #selector(showAbout))
        item(L10n.quitApp, #selector(quitApp), key: "q")
        setExpanded(false)
        refresh()
    }

    private static func snapshot(_ tracker: DailyActivityTracker) -> TimelineMenuView {
        let now = Date()
        let defaults = UserDefaults.standard
        let range = tracker.timeRange(startHour: defaults.integer(forKey: SettingsKey.timelineStartHour),
                                      endHour: defaults.integer(forKey: SettingsKey.timelineEndHour), now: now)
        return TimelineMenuView(data: tracker.data, startDate: range.start, endDate: range.end,
                                isAutoStart: range.isAutoStart,
                                summary: tracker.data.analysis(within: range.start...range.end, now: now), now: now)
    }

    func refresh() {
        timeline.rootView = Self.snapshot(timer.activityTracker)
        switch timer.state {
        case .paused: status.title = timer.pauseStatusText ?? L10n.statusPaused
        case .onBreak: status.title = L10n.statusOnBreak
        case .working:
            let time = formatTime(timer.remainingSeconds)
            if timer.isInMeeting { status.title = L10n.statusInMeeting }
            else if timer.isDeferred { status.title = (L10n.isZh ? "稍后提醒 " : "Snoozed ") + time }
            else if timer.displayInUse { status.title = (L10n.isZh ? "前台应用保持亮屏 " : "Display kept awake ") + time }
            else { status.title = L10n.statusNextBreak(time) }
        }
        pause.title = timer.state == .paused ? L10n.resumeTimer : L10n.pauseTimer
        pause.isHidden = timer.state == .onBreak
        pause.isEnabled = timer.currentPauseReason != .breakPending
        rest.isEnabled = timer.state != .onBreak
        extend.isHidden = timer.state != .working || !timer.isDeferred
    }

    private func refreshSettings() {
        for (key, row) in flags { row.state = defaults.bool(forKey: key) ? .on : .off }
        for (key, submenu) in choices {
            for row in submenu.items { row.state = defaults.integer(forKey: key) == row.tag ? .on : .off }
        }
        flags[SettingsKey.addIdleTimeInsteadOfReset]?.isEnabled = timer.pauseWhenIdle
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    private func setExpanded(_ value: Bool) {
        expanded = value
        disclosure.state = value ? .on : .off
        disclosure.setAccessibilityValue(value ? (L10n.isZh ? "已展开" : "Expanded") : (L10n.isZh ? "已收起" : "Collapsed"))
        disclosure.needsDisplay = true
        settings.forEach { $0.isHidden = !value }
        refreshSettings()
    }

    @objc private func toggleSettings() { setExpanded(!expanded) }
    @objc private func extendDelay() { timer.extendDeferral() }
    @objc private func togglePause() { timer.togglePause() }
    @objc private func restart() { timer.start() }
    @objc private func takeBreak() { timer.triggerBreakNow() }
    @objc private func showAbout() { about() }
    @objc private func showLog() { openLog() }
    @objc private func quitApp() { quit() }

    @objc private func selectValue(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        defaults.set(sender.tag, forKey: key)
        if key == SettingsKey.workDurationMinutes && timer.state == .working && !timer.isDeferred {
            timer.remainingSeconds = min(timer.workDurationSeconds, timer.remainingSeconds)
        }
        refreshSettings()
    }

    @objc private func toggleFlag(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let enabled = !defaults.bool(forKey: key)
        defaults.set(enabled, forKey: key)
        if key == SettingsKey.pauseDuringMeetings { timer.pauseDuringMeetingsSettingChanged(enabled: enabled) }
        if key == SettingsKey.pauseWhenIdle { timer.pauseWhenIdleSettingChanged(enabled: enabled) }
        refreshSettings()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { Log.warn("Login item: \(error)") }
        refreshSettings()
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let language = sender.representedObject as? String else { return }
        defaults.set(language, forKey: SettingsKey.appLanguage)
        build()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === self.menu {
            if !isOpen { setExpanded(false) }
            refresh()
        } else if menu === history {
            history.removeAllItems()
            for day in timer.activityTracker.recentDays() {
                let stats = day.analysis(within: Date.distantPast...Date.distantFuture, now: Date())
                if history.numberOfItems > 0 { history.addItem(.separator()) }
                let active = L10n.formatDuration(Int(stats.active))
                let longest = L10n.formatDuration(Int(stats.longest))
                let summary = L10n.isZh ? "活跃 \(active) · 最长 \(longest)" : "Active \(active) · Max \(longest)"
                item("\(day.dateString)   \(summary)", in: history).isEnabled = false
                let counts = BreakResult.visible.map { "\($0.label) \(stats.counts[$0, default: 0])" }
                item(counts.joined(separator: "   "), in: history).isEnabled = false
            }
            if history.numberOfItems == 0 {
                item(L10n.isZh ? "暂无历史记录" : "No history yet", in: history).isEnabled = false
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) { if menu === self.menu { isOpen = true } }
    func menuDidClose(_ menu: NSMenu) { if menu === self.menu { isOpen = false } }
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) { disclosure.needsDisplay = true }
}
