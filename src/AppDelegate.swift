import AppKit
import ServiceManagement
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var timerManager: TimerManager!
    private var statusBarTimer: Timer?
    private var menuIsOpen = false
    private var aboutWindow: NSWindow?

    // Menu items that need updating
    private var statusMenuItem: NSMenuItem!
    private var timelineMenuItem: NSMenuItem!
    private var timelineHostingView: NSHostingView<TimelineMenuView>!
    private var pauseResumeMenuItem: NSMenuItem!
    private var takeBreakNowMenuItem: NSMenuItem!
    private var workIntervalMenu: NSMenu!
    private var breakDurationMenu: NSMenu!
    private var timelineStartMenu: NSMenu!
    private var timelineEndMenu: NSMenu!
    private var idleThresholdMenu: NSMenu!
    private var languageMenu: NSMenu!
    private var pauseDuringMeetingsMenuItem: NSMenuItem!
    private var allowSkipMenuItem: NSMenuItem!
    private var pauseWhenIdleMenuItem: NSMenuItem!
    private var addIdleTimeMenuItem: NSMenuItem!
    private var muteSoundsMenuItem: NSMenuItem!
    private var hideMenuBarTimerMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!

    #if DEBUG
    private let workIntervalOptions = [1, 5, 10, 15, 20, 25, 30, 45, 60, 90]
    private let breakDurationOptions = [10, 20, 30, 60, 120, 300, 600]
    #else
    private let workIntervalOptions = [5, 10, 15, 20, 25, 30, 45, 60, 90]
    private let breakDurationOptions = [20, 30, 60, 120, 300, 600]
    #endif
    // 0 means Auto (1 min + break duration)
    private let idleThresholdOptions = [0, 30, 60, 120, 180, 300, 600]
    private let timelineStartHours = Array(0...23)
    private let timelineEndHours = Array(1...24)

    func applicationDidFinishLaunching(_ notification: Notification) {
        timerManager = TimerManager()

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        Log.info("App started (v\(version), logFile=\(Log.logFileURL.path))")
        let ud = UserDefaults.standard
        let rawIdleThreshold = ud.integer(forKey: SettingsKey.idleThresholdSeconds)
        Log.info("Config: work=\(timerManager.workDurationSeconds / 60)min, break=\(timerManager.breakDurationSeconds)s, idleThreshold=\(timerManager.idleThresholdSeconds)s (raw=\(rawIdleThreshold)), pauseDuringMeetings=\(timerManager.pauseDuringMeetings), allowSkipBreak=\(ud.bool(forKey: SettingsKey.allowSkipBreak)), muteSounds=\(timerManager.muteSounds), pauseWhenIdle=\(timerManager.pauseWhenIdle), addIdleTimeInsteadOfReset=\(timerManager.addIdleTimeInsteadOfReset), hideMenuBarTimer=\(ud.bool(forKey: SettingsKey.hideMenuBarTimer)), launchAtLogin=\(SMAppService.mainApp.status == .enabled)")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "timer", accessibilityDescription: AppConstants.appName)
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        buildMenu()
        startStatusBarTimer()
        setupUpdateSystem()
    }

    // MARK: - Menu Construction

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self

        // Status line (disabled, just for display)
        statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        // Today's timeline progress bar
        timelineHostingView = NSHostingView(rootView: makeTimelineView())
        let timelineHeight = max(68, timelineHostingView.fittingSize.height)
        timelineHostingView.frame = NSRect(x: 0, y: 0, width: 280, height: timelineHeight)
        timelineMenuItem = NSMenuItem()
        timelineMenuItem.view = timelineHostingView
        menu.addItem(timelineMenuItem)

        menu.addItem(.separator())

        // Pause / Resume
        pauseResumeMenuItem = NSMenuItem(title: L10n.pauseTimer, action: #selector(togglePause), keyEquivalent: "p")
        pauseResumeMenuItem.target = self
        menu.addItem(pauseResumeMenuItem)

        let restartItem = NSMenuItem(title: L10n.restartTimer, action: #selector(restartTimer), keyEquivalent: "r")
        restartItem.target = self
        menu.addItem(restartItem)

        takeBreakNowMenuItem = NSMenuItem(title: L10n.takeBreakNow, action: #selector(takeBreakNow), keyEquivalent: "b")
        takeBreakNowMenuItem.target = self
        menu.addItem(takeBreakNowMenuItem)

        menu.addItem(.separator())

        // Work Interval submenu
        let workItem = NSMenuItem(title: L10n.workInterval, action: nil, keyEquivalent: "")
        workIntervalMenu = NSMenu()
        for minutes in workIntervalOptions {
            let item = NSMenuItem(title: L10n.formatMinutes(minutes), action: #selector(setWorkInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            workIntervalMenu.addItem(item)
        }
        workItem.submenu = workIntervalMenu
        menu.addItem(workItem)

        // Break Duration submenu
        let breakItem = NSMenuItem(title: L10n.breakDuration, action: nil, keyEquivalent: "")
        breakDurationMenu = NSMenu()
        for seconds in breakDurationOptions {
            let item = NSMenuItem(title: L10n.formatDuration(seconds), action: #selector(setBreakDuration(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            breakDurationMenu.addItem(item)
        }
        breakItem.submenu = breakDurationMenu
        menu.addItem(breakItem)

        // Timeline Range submenu
        let timelineRangeItem = NSMenuItem(title: L10n.timelineRange, action: nil, keyEquivalent: "")
        let timelineRangeMenu = NSMenu()

        let startItem = NSMenuItem(title: L10n.timelineStartTime, action: nil, keyEquivalent: "")
        timelineStartMenu = NSMenu()
        let autoStartItem = NSMenuItem(title: L10n.timelineStartAuto, action: #selector(setTimelineStartHour(_:)), keyEquivalent: "")
        autoStartItem.target = self
        autoStartItem.tag = -1
        timelineStartMenu.addItem(autoStartItem)
        timelineStartMenu.addItem(.separator())
        for hour in timelineStartHours {
            let item = NSMenuItem(title: L10n.formatHour(hour), action: #selector(setTimelineStartHour(_:)), keyEquivalent: "")
            item.target = self
            item.tag = hour
            timelineStartMenu.addItem(item)
        }
        startItem.submenu = timelineStartMenu
        timelineRangeMenu.addItem(startItem)

        let endItem = NSMenuItem(title: L10n.timelineEndTime, action: nil, keyEquivalent: "")
        timelineEndMenu = NSMenu()
        for hour in timelineEndHours {
            let item = NSMenuItem(title: L10n.formatHour(hour), action: #selector(setTimelineEndHour(_:)), keyEquivalent: "")
            item.target = self
            item.tag = hour
            timelineEndMenu.addItem(item)
        }
        endItem.submenu = timelineEndMenu
        timelineRangeMenu.addItem(endItem)

        timelineRangeItem.submenu = timelineRangeMenu
        menu.addItem(timelineRangeItem)

        // Advanced Settings submenu
        let advancedItem = NSMenuItem(title: L10n.advancedSettings, action: nil, keyEquivalent: "")
        let advancedMenu = NSMenu()

        pauseDuringMeetingsMenuItem = NSMenuItem(title: L10n.pauseDuringMeetings, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        pauseDuringMeetingsMenuItem.target = self
        pauseDuringMeetingsMenuItem.representedObject = SettingsKey.pauseDuringMeetings
        advancedMenu.addItem(pauseDuringMeetingsMenuItem)

        pauseWhenIdleMenuItem = NSMenuItem(title: L10n.pauseWhenIdle, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        pauseWhenIdleMenuItem.target = self
        pauseWhenIdleMenuItem.representedObject = SettingsKey.pauseWhenIdle
        advancedMenu.addItem(pauseWhenIdleMenuItem)

        addIdleTimeMenuItem = NSMenuItem(title: L10n.addIdleTimeInsteadOfReset, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        addIdleTimeMenuItem.target = self
        addIdleTimeMenuItem.representedObject = SettingsKey.addIdleTimeInsteadOfReset
        advancedMenu.addItem(addIdleTimeMenuItem)

        // Idle Threshold submenu (nested inside Advanced Settings)
        let idleItem = NSMenuItem(title: L10n.idleThreshold, action: nil, keyEquivalent: "")
        idleThresholdMenu = NSMenu()
        for seconds in idleThresholdOptions {
            let title = seconds == 0 ? L10n.idleThresholdAuto : L10n.formatDuration(seconds)
            let item = NSMenuItem(title: title, action: #selector(setIdleThreshold(_:)), keyEquivalent: "")
            item.target = self
            item.tag = seconds
            idleThresholdMenu.addItem(item)
        }
        idleItem.submenu = idleThresholdMenu
        advancedMenu.addItem(idleItem)

        advancedMenu.addItem(.separator())

        allowSkipMenuItem = NSMenuItem(title: L10n.allowSkipBreak, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        allowSkipMenuItem.target = self
        allowSkipMenuItem.representedObject = SettingsKey.allowSkipBreak
        advancedMenu.addItem(allowSkipMenuItem)

        muteSoundsMenuItem = NSMenuItem(title: L10n.muteSounds, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        muteSoundsMenuItem.target = self
        muteSoundsMenuItem.representedObject = SettingsKey.muteSounds
        advancedMenu.addItem(muteSoundsMenuItem)

        advancedMenu.addItem(.separator())

        let openLogItem = NSMenuItem(title: L10n.openLogFile, action: #selector(openLogFile), keyEquivalent: "")
        openLogItem.target = self
        advancedMenu.addItem(openLogItem)

        advancedItem.submenu = advancedMenu
        menu.addItem(advancedItem)

        menu.addItem(.separator())

        hideMenuBarTimerMenuItem = NSMenuItem(title: L10n.hideMenuBarTimer, action: #selector(toggleBoolSetting(_:)), keyEquivalent: "")
        hideMenuBarTimerMenuItem.target = self
        hideMenuBarTimerMenuItem.representedObject = SettingsKey.hideMenuBarTimer
        menu.addItem(hideMenuBarTimerMenuItem)

        menu.addItem(.separator())

        // Language submenu
        let languageItem = NSMenuItem(title: L10n.languageMenu, action: nil, keyEquivalent: "")
        languageMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(title: lang.displayName, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.rawValue
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        launchAtLoginMenuItem = NSMenuItem(title: L10n.launchAtLogin, action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginMenuItem.target = self
        menu.addItem(launchAtLoginMenuItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: L10n.aboutApp, action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: L10n.quitApp, action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - NSMenuDelegate — update items right before the menu opens

    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            menuIsOpen = true
            updateMenuItems()
        }
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            menuIsOpen = false
        }
    }

    private func updateStatusText() {
        switch timerManager.state {
        case .working:
            if timerManager.isInMeeting {
                statusMenuItem.title = L10n.statusInMeeting
            } else {
                statusMenuItem.title = L10n.statusNextBreak(formatTime(timerManager.remainingSeconds))
            }
        case .onBreak:
            statusMenuItem.title = L10n.statusOnBreak
        case .paused:
            statusMenuItem.title = timerManager.pauseStatusText ?? L10n.statusPaused
        }
    }

    private func updateMenuItems() {
        updateStatusText()
        updateTimelineView()

        // Pause / Resume
        switch timerManager.state {
        case .working:
            pauseResumeMenuItem.title = L10n.pauseTimer
            pauseResumeMenuItem.isEnabled = true
            pauseResumeMenuItem.isHidden = false
        case .paused:
            pauseResumeMenuItem.title = L10n.resumeTimer
            pauseResumeMenuItem.isEnabled = timerManager.currentPauseReason != .meeting && timerManager.currentPauseReason != .breakPending
            pauseResumeMenuItem.isHidden = false
        default:
            pauseResumeMenuItem.isHidden = true
        }

        // Take Break Now
        takeBreakNowMenuItem.isEnabled = timerManager.state != .onBreak

        // Work interval checkmarks
        let currentWork = UserDefaults.standard.integer(forKey: SettingsKey.workDurationMinutes)
        for item in workIntervalMenu.items {
            item.state = item.tag == currentWork ? .on : .off
        }

        // Break duration checkmarks
        let currentBreak = UserDefaults.standard.integer(forKey: SettingsKey.breakDurationSeconds)
        for item in breakDurationMenu.items {
            item.state = item.tag == currentBreak ? .on : .off
        }

        // Timeline range checkmarks
        let currentStartHour = UserDefaults.standard.integer(forKey: SettingsKey.timelineStartHour)
        for item in timelineStartMenu.items where !item.isSeparatorItem {
            item.state = item.tag == currentStartHour ? .on : .off
        }
        let currentEndHour = UserDefaults.standard.integer(forKey: SettingsKey.timelineEndHour)
        for item in timelineEndMenu.items where !item.isSeparatorItem {
            item.state = item.tag == currentEndHour ? .on : .off
        }

        // Idle threshold checkmarks
        let currentIdle = UserDefaults.standard.integer(forKey: SettingsKey.idleThresholdSeconds)
        for item in idleThresholdMenu.items {
            item.state = item.tag == currentIdle ? .on : .off
        }

        // Language checkmarks
        let currentLang = L10n.language.rawValue
        for item in languageMenu.items {
            item.state = (item.representedObject as? String) == currentLang ? .on : .off
        }

        // Toggle states
        pauseDuringMeetingsMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.pauseDuringMeetings) ? .on : .off
        pauseWhenIdleMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.pauseWhenIdle) ? .on : .off
        addIdleTimeMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.addIdleTimeInsteadOfReset) ? .on : .off
        allowSkipMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.allowSkipBreak) ? .on : .off
        muteSoundsMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.muteSounds) ? .on : .off
        hideMenuBarTimerMenuItem.state = UserDefaults.standard.bool(forKey: SettingsKey.hideMenuBarTimer) ? .on : .off
        launchAtLoginMenuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // MARK: - Status bar title updates

    private func startStatusBarTimer() {
        updateStatusBarTitle()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateStatusBarTitle()
                if self.menuIsOpen {
                    self.updateStatusText()
                    self.updateTimelineView()
                }
            }
        }
        // .common includes both default and eventTracking modes,
        // so updates work even while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        statusBarTimer = timer
    }

    private func updateStatusBarTitle() {
        let icon: String
        switch timerManager.state {
        case .working: icon = timerManager.isInMeeting ? "video.fill" : "timer"
        case .onBreak: icon = "cup.and.saucer.fill"
        case .paused:
            switch timerManager.currentPauseReason {
            case .meeting, .breakPending: icon = "video.fill"
            case .idle: icon = "moon.zzz"
            default: icon = "pause.circle"
            }
        }

        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        button.wantsLayer = true

        if timerManager.isInBreakWarning {
            let text = " \(timerManager.menuBarText) "
            button.attributedTitle = NSAttributedString(
                string: text,
                attributes: [
                    .foregroundColor: NSColor.white,
                    .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
                ]
            )
            button.contentTintColor = .white
            button.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.9).cgColor
            button.layer?.cornerRadius = 5
        } else {
            button.contentTintColor = nil
            button.layer?.backgroundColor = NSColor.clear.cgColor
            button.layer?.cornerRadius = 0
            if UserDefaults.standard.bool(forKey: SettingsKey.hideMenuBarTimer) {
                button.title = ""
            } else {
                button.title = " \(timerManager.menuBarText)"
            }
        }
    }

    // MARK: - Actions

    @objc private func togglePause() {
        timerManager.togglePause()
    }

    @objc private func restartTimer() {
        Log.info("Timer restarted by user")
        timerManager.start()
    }

    @objc private func takeBreakNow() {
        timerManager.triggerBreakNow()
    }

    @objc private func setWorkInterval(_ sender: NSMenuItem) {
        Log.info("Work interval changed to \(sender.tag) min")
        UserDefaults.standard.set(sender.tag, forKey: SettingsKey.workDurationMinutes)
        if timerManager.state == .working {
            let newDuration = timerManager.workDurationSeconds
            if timerManager.remainingSeconds > newDuration {
                timerManager.remainingSeconds = newDuration
            }
        }
    }

    @objc private func setBreakDuration(_ sender: NSMenuItem) {
        Log.info("Break duration changed to \(sender.tag)s")
        UserDefaults.standard.set(sender.tag, forKey: SettingsKey.breakDurationSeconds)
    }

    @objc private func setTimelineStartHour(_ sender: NSMenuItem) {
        Log.info("Timeline start hour changed to \(sender.tag) (-1 = auto)")
        UserDefaults.standard.set(sender.tag, forKey: SettingsKey.timelineStartHour)
        updateTimelineView()
    }

    @objc private func setTimelineEndHour(_ sender: NSMenuItem) {
        Log.info("Timeline end hour changed to \(sender.tag)")
        UserDefaults.standard.set(sender.tag, forKey: SettingsKey.timelineEndHour)
        updateTimelineView()
    }

    @objc private func setIdleThreshold(_ sender: NSMenuItem) {
        Log.info("Idle threshold changed to \(sender.tag)s (0 = auto)")
        UserDefaults.standard.set(sender.tag, forKey: SettingsKey.idleThresholdSeconds)
    }

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        Log.info("Language changed to \(raw)")
        UserDefaults.standard.set(raw, forKey: SettingsKey.appLanguage)
        buildMenu()
        updateStatusBarTitle()
    }

    @objc private func toggleBoolSetting(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let newValue = !UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(newValue, forKey: key)
        Log.info("Setting '\(key)' changed to \(newValue)")

        // Some toggles need to reconcile the current timer state, otherwise
        // disabling the feature while it's actively pausing the timer would
        // leave the timer stranded (the resume path lives inside the gated
        // periodic check).
        switch key {
        case SettingsKey.pauseDuringMeetings:
            timerManager.pauseDuringMeetingsSettingChanged(enabled: newValue)
        case SettingsKey.pauseWhenIdle:
            timerManager.pauseWhenIdleSettingChanged(enabled: newValue)
        default:
            break
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let currentlyEnabled = SMAppService.mainApp.status == .enabled
        let newStatus = !currentlyEnabled
        try? currentlyEnabled ? SMAppService.mainApp.unregister() : SMAppService.mainApp.register()
        Log.info("Launch at login changed to \(newStatus)")
    }

    @objc private func showAbout() {
        // If already open, just bring to front
        if let existingWindow = aboutWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let aboutVC = AboutViewController()

        let window = NSWindow(contentViewController: aboutVC)
        window.styleMask = [.titled, .closable, .resizable]
        window.title = L10n.aboutApp
        window.setContentSize(NSSize(width: 700, height: 520))
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self

        // Switch from accessory to regular mode so the window appears in the Dock
        NSApp.setActivationPolicy(.regular)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        aboutWindow = window
    }

    // MARK: - Update System

    private func setupUpdateSystem() {
        let manager = UpdateManager.shared

        manager.onAutomaticUpdateFound = { [weak self] updateInfo in
            self?.presentUpdateDialog(for: updateInfo)
        }

        manager.startPeriodicChecks()
    }

    private func presentUpdateDialog(for updateInfo: UpdateInfo) {
        let vc = UpdateDialogViewController(
            updateInfo: updateInfo,
            onUpdate: {
                Task {
                    do {
                        try await UpdateManager.shared.downloadAndInstall(updateInfo)
                    } catch {
                        let alert = NSAlert()
                        alert.messageText = "Update failed"
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .critical
                        alert.addButton(withTitle: "OK")
                        alert.runModal()
                    }
                }
            },
            onSkip: {
                UpdateManager.shared.skippedVersion = updateInfo.version
            }
        )

        let window = NSWindow(contentViewController: vc)
        window.styleMask = [.titled, .closable]
        window.title = "Software Update"

        // Present as a sheet on the key window, or as a regular window if none
        if let keyWindow = NSApp.keyWindow {
            keyWindow.beginSheet(window) { _ in }
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window == aboutWindow else { return }
        aboutWindow = nil
        // Return to accessory mode when the about window is closed
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func openLogFile() {
        Log.ensureLogFileExists()
        Log.flush()
        if !NSWorkspace.shared.open(Log.logFileURL) {
            NSWorkspace.shared.activateFileViewerSelecting([Log.logFileURL])
        }
    }

    @objc private func quitApp() {
        Log.info("App quitting")
        NSApplication.shared.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        timerManager?.activityTracker.save()
        Log.info("App terminated")
        Log.flush()
    }

    // MARK: - Helpers

    private func makeTimelineView() -> TimelineMenuView {
        let now = Date()
        let startHour = UserDefaults.standard.integer(forKey: SettingsKey.timelineStartHour)
        let endHour = UserDefaults.standard.integer(forKey: SettingsKey.timelineEndHour)
        let range = timerManager.activityTracker.timeRange(startHour: startHour, endHour: endHour, now: now)
        let totals = timerManager.activityTracker.totals(within: range.start...range.end)
        return TimelineMenuView(
            data: timerManager.activityTracker.data,
            startDate: range.start,
            endDate: range.end,
            isAutoStart: range.isAutoStart,
            activeSeconds: totals.activeSeconds,
            idleSeconds: totals.idleSeconds,
            breakCount: totals.breakCount,
            now: now
        )
    }

    private func updateTimelineView() {
        guard timelineHostingView != nil else { return }
        timelineHostingView.rootView = makeTimelineView()
    }

    private func formatBreakDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return "\(seconds) sec"
        } else {
            return "\(seconds / 60) min"
        }
    }
}
