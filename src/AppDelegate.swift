import AppKit
import ServiceManagement
import SwiftUI

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var timerManager: TimerManager!
    private var statusBarTimer: Timer?
    private var statusMenu: StatusMenu!
    private var updateWindow: NSWindow?
    private var aboutWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try LegacyMigration.run()
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "息目 XiMu · 无法迁移旧版数据 / Migration failed"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        timerManager = TimerManager()
        if UserDefaults.standard.bool(forKey: "restoreLoginItem") {
            do {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                UserDefaults.standard.removeObject(forKey: "restoreLoginItem")
            } catch {
                Log.warn("Login item registration failed: \(error)")
            }
        }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        Log.info("App started (v\(version), logFile=\(Log.logFileURL.path))")
        let ud = UserDefaults.standard
        let rawIdleThreshold = ud.integer(forKey: SettingsKey.idleThresholdSeconds)
        Log.info("Config: work=\(timerManager.workDurationSeconds / 60)min, break=\(timerManager.breakDurationSeconds)s, idleThreshold=\(timerManager.idleThresholdSeconds)s (raw=\(rawIdleThreshold)), pauseDuringMeetings=\(timerManager.pauseDuringMeetings), allowSkipBreak=\(ud.bool(forKey: SettingsKey.allowSkipBreak)), muteSounds=\(timerManager.muteSounds), pauseWhenIdle=\(timerManager.pauseWhenIdle), addIdleTimeInsteadOfReset=\(timerManager.addIdleTimeInsteadOfReset), hideMenuBarTimer=\(ud.bool(forKey: SettingsKey.hideMenuBarTimer)), launchAtLogin=\(SMAppService.mainApp.status == .enabled)")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.brandIcon
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        statusMenu = StatusMenu(timer: timerManager,
                                about: { [weak self] in self?.showAbout() },
                                openLog: { [weak self] in self?.openLogFile() },
                                quit: { [weak self] in self?.quitApp() })
        statusItem.menu = statusMenu.menu
        startStatusBarTimer()
        setupUpdateSystem()
    }

    // MARK: - Status bar title updates

    private func startStatusBarTimer() {
        updateStatusBarTitle()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateStatusBarTitle()
                if self.statusMenu.isOpen {
                    if self.timerManager.state == .onBreak { self.statusMenu.menu.cancelTracking() }
                    else { self.statusMenu.refresh() }
                }
            }
        }
        // .common includes both default and eventTracking modes,
        // so updates work even while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        statusBarTimer = timer
    }

    private static let brandIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let sun = NSBezierPath()
            sun.move(to: NSPoint(x: 3, y: 10))
            sun.curve(to: NSPoint(x: 15, y: 10), controlPoint1: NSPoint(x: 3, y: 18),
                      controlPoint2: NSPoint(x: 15, y: 18))
            sun.curve(to: NSPoint(x: 3, y: 10), controlPoint1: NSPoint(x: 12, y: 8),
                      controlPoint2: NSPoint(x: 6, y: 8))
            sun.fill()
            let lid = NSBezierPath()
            lid.lineWidth = 1.8
            lid.lineCapStyle = .round
            lid.move(to: NSPoint(x: 1.5, y: 9))
            lid.curve(to: NSPoint(x: 16.5, y: 9), controlPoint1: NSPoint(x: 5, y: 5.4),
                      controlPoint2: NSPoint(x: 13, y: 5.4))
            for offset in [CGFloat(-4), 0, 4] {
                lid.move(to: NSPoint(x: 9 + offset, y: offset == 0 ? 6.3 : 7))
                lid.line(to: NSPoint(x: 9 + offset * 1.4, y: offset == 0 ? 2.7 : 4))
            }
            lid.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = L10n.appName
        return image
    }()

    private func updateStatusBarTitle() {
        let icon: String
        switch timerManager.state {
        case .working:
            icon = timerManager.isInMeeting ? "video.fill" : (timerManager.isDeferred ? "clock.arrow.circlepath" : "timer")
        case .onBreak: icon = "cup.and.saucer.fill"
        case .paused:
            switch timerManager.currentPauseReason {
            case .breakPending: icon = "video.fill"
            case .idle: icon = "moon.zzz"
            default: icon = "pause.circle"
            }
        }

        guard let button = statusItem.button else { return }
        button.image = icon == "timer" ? Self.brandIcon : NSImage(systemSymbolName: icon, accessibilityDescription: nil)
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
        if let updateWindow, updateWindow.isVisible {
            updateWindow.makeKeyAndOrderFront(nil)
            return
        }
        let vc = UpdateDialogViewController(
            updateInfo: updateInfo,
            onUpdate: {
                Task {
                    do {
                        try await UpdateManager.shared.downloadAndInstall(updateInfo)
                    } catch {
                        let alert = NSAlert()
                        alert.messageText = L10n.updateFailedTitle
                        alert.informativeText = error.localizedDescription
                        alert.alertStyle = .critical
                        alert.addButton(withTitle: L10n.okButton)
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
        window.title = L10n.updateAvailableTitle

        // Present as a sheet on the key window, or as a regular window if none
        if let keyWindow = aboutWindow, keyWindow.isVisible, keyWindow.attachedSheet == nil {
            keyWindow.beginSheet(window) { _ in }
        } else {
            updateWindow = window
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === updateWindow { updateWindow = nil; return }
        guard window === aboutWindow else { return }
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
        timerManager?.terminate()
        Log.info("App terminated")
        Log.flush()
    }

}
