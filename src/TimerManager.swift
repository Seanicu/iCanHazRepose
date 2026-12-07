import Foundation
import Combine
import AppKit
import CoreGraphics
import IOKit.pwr_mgt

enum TimerState: String {
    case working
    case onBreak
    case paused
}

enum PauseReason: String {
    case manual
    case meeting
    case idle
    case breakPending  // Work timer expired during meeting, waiting for meeting to end
}

enum SettingsKey {
    static let workDurationMinutes = "workDurationMinutes"
    static let breakDurationSeconds = "breakDurationSeconds"
    static let idleThresholdSeconds = "idleThresholdSeconds"
    static let pauseDuringMeetings = "pauseDuringMeetings"
    static let allowSkipBreak = "allowSkipBreak"
    static let muteSounds = "muteSounds"
    static let pauseWhenIdle = "pauseWhenIdle"
    static let addIdleTimeInsteadOfReset = "addIdleTimeInsteadOfReset"
    static let appLanguage = "appLanguage"
    static let skippedUpdate = "skippedUpdate"
    static let hideMenuBarTimer = "hideMenuBarTimer"
    static let timelineStartHour = "timelineStartHour"
    static let timelineEndHour = "timelineEndHour"
}

@MainActor
class TimerManager: ObservableObject {
    @Published var state: TimerState = .working
    @Published var remainingSeconds: Int = 0

    private var timerCancellable: AnyCancellable?
    private var tickCount: Int = 0
    private var secondsBeforePause: Int = 0
    private var pauseReason: PauseReason = .manual
    private var breakStartTime: Date = .distantPast
    private var graceAnimTask: Task<Void, Never>?
    private var wasInMeeting: Bool = false
    private var wasIdle: Bool = false
    private var wasIdleSuppressedByAssertion: Bool = false
    private var idleStartTime: Date?
    private var sleepStartTime: Date?
    private var lastTickDate: Date?
    private var justWokeUp: Bool = false

    private var stateDescription: String {
        switch state {
        case .working: return "working"
        case .onBreak: return "onBreak"
        case .paused:  return "paused(\(pauseReason.rawValue))"
        }
    }

    let meetingDetector = MeetingDetector()
    let overlayManager = OverlayManager()
    let activityTracker = DailyActivityTracker()
    private let postMeetingBreakDelay = 5
    let breakGracePeriod: TimeInterval = 3.0
    let warningThresholdSeconds = 30

    var isInBreakWarning: Bool {
        state == .working && !isInMeeting && remainingSeconds > 0 && remainingSeconds <= warningThresholdSeconds
    }

    @Published var isInGracePeriod: Bool = false
    @Published var graceProgress: Double = 1

    // Activity to prevent App Nap
    private var activity: NSObjectProtocol?

    var workDurationSeconds: Int {
        UserDefaults.standard.integer(forKey: SettingsKey.workDurationMinutes).clamped(to: 1...120) * 60
    }

    var breakDurationSeconds: Int {
        let val = UserDefaults.standard.integer(forKey: SettingsKey.breakDurationSeconds)
        // FIXME: clamp to 9:59 due to UI issues
        return val.clamped(to: 5...599)
    }

    var pauseDuringMeetings: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.pauseDuringMeetings)
    }

    var muteSounds: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.muteSounds)
    }

    var pauseWhenIdle: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.pauseWhenIdle)
    }

    var addIdleTimeInsteadOfReset: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.addIdleTimeInsteadOfReset)
    }

    var menuBarText: String {
        switch state {
        case .working:
            return formatTime(remainingSeconds)
        case .onBreak:
            return L10n.menuBarBreak(formatTime(remainingSeconds))
        case .paused:
            switch pauseReason {
            case .meeting:
                return L10n.menuBarMeeting(formatTime(secondsBeforePause))
            case .breakPending:
                return L10n.menuBarMeetingPending
            case .idle:
                return L10n.menuBarIdle
            case .manual:
                return L10n.menuBarPaused(formatTime(secondsBeforePause))
            }
        }
    }

    var pauseStatusText: String? {
        guard state == .paused else { return nil }
        switch pauseReason {
        case .meeting:
            return L10n.statusPausedMeeting(meetingDetector.meetingSource)
        case .breakPending:
            return L10n.statusBreakPending(meetingDetector.meetingSource)
        case .idle:
            return L10n.statusPausedIdle
        case .manual:
            return L10n.statusPaused
        }
    }

    var currentPauseReason: PauseReason? {
        state == .paused ? pauseReason : nil
    }

    var isInMeeting: Bool {                                                                                                                             
        meetingDetector.isInMeeting                                                                                                                     
    } 

    init() {
        // Register defaults
        UserDefaults.standard.register(defaults: [
            SettingsKey.workDurationMinutes: 20,
            SettingsKey.breakDurationSeconds: 30,
            SettingsKey.idleThresholdSeconds: 0,
            SettingsKey.pauseDuringMeetings: true,
            SettingsKey.allowSkipBreak: true,
            SettingsKey.muteSounds: false,
            SettingsKey.pauseWhenIdle: true,
            SettingsKey.addIdleTimeInsteadOfReset: false,
            SettingsKey.appLanguage: AppLanguage.zh.rawValue,
            SettingsKey.hideMenuBarTimer: false,
            SettingsKey.timelineStartHour: -1,
            SettingsKey.timelineEndHour: 24,
        ])
        // Start timer and ticker (ticker runs for app lifetime)
        remainingSeconds = workDurationSeconds
        state = .working
        activityTracker.recordSample(kind: .active)
        startTicking()

        // Track system sleep/wake — sleep time isn't work time
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleSleep()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWake()
            }
        }
    }

    private func handleSleep() {
        sleepStartTime = Date()
        Log.info("System going to sleep (state=\(stateDescription), remaining=\(remainingSeconds)s)")
    }

    private func handleWake() {
        justWokeUp = true
        let sleptSeconds: Int
        let now = Date()
        if let sleepStart = sleepStartTime {
            sleptSeconds = max(0, Int(now.timeIntervalSince(sleepStart)))
            activityTracker.recordIdleInterval(from: sleepStart, to: now)
            sleepStartTime = nil
        } else {
            sleptSeconds = workDurationSeconds
        }

        switch state {
        case .working:
            let previous = remainingSeconds
            if addIdleTimeInsteadOfReset {
                let updated = min(workDurationSeconds, remainingSeconds + sleptSeconds)
                Log.info("Timer recovered after system wake (slept=\(sleptSeconds)s, remaining \(previous)s -> \(updated)s)")
                remainingSeconds = updated
            } else {
                Log.info("Timer restarted after system wake (slept=\(sleptSeconds)s, remaining \(previous)s -> \(workDurationSeconds)s)")
                remainingSeconds = workDurationSeconds
            }
        case .onBreak:
            Log.info("Break dismissed after system wake (slept=\(sleptSeconds)s), timer restarted -> \(workDurationSeconds)s")
            overlayManager.dismissOverlay()
            remainingSeconds = workDurationSeconds
            state = .working
        case .paused:
            Log.info("System woke while paused (state=\(stateDescription), slept=\(sleptSeconds)s, secondsBeforePause=\(secondsBeforePause)s)")
        }
    }

    func start() {
        Log.info("Timer started: work=\(workDurationSeconds / 60)min, break=\(breakDurationSeconds)s")
        idleStartTime = nil
        wasIdle = false
        remainingSeconds = workDurationSeconds
        state = .working
    }

    func pause() {
        guard state == .working else { return }
        Log.info("Timer paused by user")
        secondsBeforePause = remainingSeconds
        state = .paused
        pauseReason = .manual
    }

    func resume() {
        guard state == .paused else { return }
        Log.info("Timer resumed by user")
        idleStartTime = nil
        wasIdle = false
        remainingSeconds = secondsBeforePause
        state = .working
        pauseReason = .manual
    }

    func skipBreak(reason: String = "user") {
        Log.info("Break overlay closed: skipped (\(reason), remainingBreak=\(remainingSeconds)s) -> reset work timer to \(workDurationSeconds)s")
        activityTracker.markLastBreakSkipped()
        graceAnimTask?.cancel()
        graceAnimTask = nil
        isInGracePeriod = false
        idleStartTime = nil
        wasIdle = false
        overlayManager.dismissOverlay()
        remainingSeconds = workDurationSeconds
        state = .working
    }

    func togglePause() {
        if state == .working {
            pause()
        } else if state == .paused && pauseReason != .meeting && pauseReason != .breakPending {
            resume()
        }
    }

    func triggerBreakNow() {
        guard state != .onBreak else { return }
        Log.info("Break triggered manually by user")
        idleStartTime = nil
        wasIdle = false
        pauseReason = .manual
        startBreak(ignoreMeeting: true)
    }

    // Called when the user toggles "Pause During Meetings".
    func pauseDuringMeetingsSettingChanged(enabled: Bool) {
        guard !enabled, state == .paused else { return }
        switch pauseReason {
        case .meeting, .breakPending:
            Log.info("Pause During Meetings disabled while in meeting pause — resuming")
            wasInMeeting = false
            remainingSeconds = workDurationSeconds
            state = .working
            pauseReason = .manual
        default:
            break
        }
    }

    // Called when the user toggles "Pause When Idle".
    func pauseWhenIdleSettingChanged(enabled: Bool) {
        guard !enabled, state == .paused, pauseReason == .idle else { return }
        Log.info("Pause When Idle disabled while idle — resuming")
        wasIdle = false
        resumeFromIdle()
    }

    // MARK: - Private

    private func startTicking() {
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated,
            reason: "Break timer running"
        )

        timerCancellable = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func tick() {
        tickCount += 1

        let now = Date()
        if let prev = lastTickDate {
            let delta = now.timeIntervalSince(prev)
            if delta > 5 && !justWokeUp {
                Log.warn("Timer tick gap detected: \(Int(delta))s (state=\(stateDescription), remaining=\(remainingSeconds)s)")
            }
        }
        lastTickDate = now
        justWokeUp = false

        // Check for meetings and idle every 5 seconds
        if tickCount % 5 == 0 {
            if pauseDuringMeetings { checkMeetingStatus() }
            if pauseWhenIdle { checkIdleStatus() }
        }

        // Record daily timeline activity sample
        let currentActivityKind: ActivityKind = ((state == .paused && pauseReason == .idle) || state == .onBreak) ? .idle : .active
        activityTracker.recordSample(kind: currentActivityKind, at: now)

        // Periodic heartbeat every 5 minutes (300 ticks) for diagnostics
        if tickCount % 300 == 0 {
            let idleTime = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            let hasAssertion = hasActiveDisplaySleepAssertion()
            Log.info("Heartbeat: state=\(stateDescription), remaining=\(formatTime(remainingSeconds)) (\(remainingSeconds)s), inMeeting=\(isInMeeting) (\(meetingDetector.meetingSource ?? "none")), idle=\(Int(idleTime))s/\(idleThresholdSeconds)s, displaySleepAssertion=\(hasAssertion)")
        }

        switch state {
        case .paused:
            break

        case .working:
            remainingSeconds -= 1
            if remainingSeconds <= 0 {
                startBreak()
            }

        case .onBreak:
            let elapsed = Date().timeIntervalSince(breakStartTime)
            if elapsed >= breakGracePeriod {
                if isInGracePeriod {
                    isInGracePeriod = false
                    graceAnimTask?.cancel()
                    graceAnimTask = nil
                }
                graceProgress = 1
                remainingSeconds -= 1
                if remainingSeconds <= 0 {
                    endBreak()
                }
            }
        }
    }

    // MARK: - Fullscreen Detection

    func isFrontmostAppFullscreen() -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }

        for window in windowList {
            let layer = window[kCGWindowLayer as String] as? Int64 ?? -1
            let alpha = window[kCGWindowAlpha as String] as? Double ?? 0
            guard layer == 0, alpha > 0.5 else { continue }

            let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
            let w = bounds["Width"] ?? 0
            let h = bounds["Height"] ?? 0
            let x = bounds["X"] ?? 0
            let y = bounds["Y"] ?? 0

            for screen in NSScreen.screens {
                let sf = screen.frame
                if abs(w - sf.width) < 2 && abs(h - sf.height) < 2 &&
                   abs(x - sf.minX) < 2 && abs(y - sf.minY) < 2 {
                    return true
                }
            }
        }
        return false
    }

    private func startBreak(ignoreMeeting: Bool = false) {
        // Check for meeting immediately before showing break overlay
        if !ignoreMeeting && pauseDuringMeetings {
            meetingDetector.check()
            if meetingDetector.isInMeeting {
                Log.info("Break overlay suppressed: meeting in progress (\(meetingDetector.meetingSource ?? "unknown")) -> state=paused(breakPending)")
                secondsBeforePause = 0
                state = .paused
                pauseReason = .breakPending
                return
            }
        }

        remainingSeconds = breakDurationSeconds
        state = .onBreak
        breakStartTime = Date()
        activityTracker.recordBreakTriggered(at: breakStartTime)
        isInGracePeriod = true
        graceProgress = 0
        startGraceAnimation()

        let isFullscreen = isFrontmostAppFullscreen()
        let screenCount = NSScreen.screens.count
        let hasMainScreen = NSScreen.main != nil
        if isFullscreen {
            overlayManager.showCompactBreakOverlay(timerManager: self)
            Log.info("Break overlay triggered: compact overlay (fullscreen detected, duration=\(breakDurationSeconds)s, screens=\(screenCount), hasMain=\(hasMainScreen), manual=\(ignoreMeeting))")
        } else {
            overlayManager.showBreakOverlay(timerManager: self)
            Log.info("Break overlay triggered: full overlay (duration=\(breakDurationSeconds)s, screens=\(screenCount), hasMain=\(hasMainScreen), manual=\(ignoreMeeting))")
        }

        if !muteSounds { NSSound(named: "Glass")?.play() }
    }

    private func endBreak() {
        Log.info("Break overlay closed: timeout completed -> restarting work timer (\(workDurationSeconds)s)")
        graceAnimTask?.cancel()
        graceAnimTask = nil
        if !muteSounds { NSSound(named: "Blow")?.play() }
        overlayManager.dismissWithAnimation { [weak self] in
            guard let self else { return }
            self.remainingSeconds = self.workDurationSeconds
            self.state = .working
        }
    }

    private func startGraceAnimation() {
        graceAnimTask?.cancel()
        graceAnimTask = Task { [weak self] in
            guard let self else { return }
            let start = Date()
            while !Task.isCancelled {
                let elapsed = Date().timeIntervalSince(start)
                if elapsed >= self.breakGracePeriod { break }
                let progress = min(1.0, elapsed / self.breakGracePeriod)
                await MainActor.run { [weak self] in
                    self?.graceProgress = progress
                }
                try? await Task.sleep(nanoseconds: 50_000_000) // 50 ms
            }
            if !Task.isCancelled {
                await MainActor.run { [weak self] in
                    self?.graceProgress = 1
                }
            }
        }
    }

    private func checkMeetingStatus() {
        meetingDetector.check()

        if meetingDetector.isInMeeting {
            if !wasInMeeting {
                Log.info("Meeting mode entered (\(meetingDetector.meetingSource ?? "unknown"), state=\(stateDescription), remaining=\(remainingSeconds)s)")
                wasInMeeting = true
            }
            // Timer keeps running during meetings when working — no pause
            if state == .onBreak {
                // If a meeting starts during a break, skip the break
                skipBreak(reason: "meeting started")
                secondsBeforePause = remainingSeconds
                state = .paused
                pauseReason = .meeting
            }
        } else {
            if wasInMeeting {
                Log.info("Meeting mode left (state=\(stateDescription), remaining=\(remainingSeconds)s)")
                wasInMeeting = false
            }
            if state == .paused && pauseReason == .breakPending {
                // Meeting ended with break pending — short countdown then break
                Log.info("Pending break scheduled in \(postMeetingBreakDelay)s after meeting ended")
                remainingSeconds = postMeetingBreakDelay
                state = .working
            } else if state == .paused && pauseReason == .meeting {
                // Meeting ended (break was skipped), resume
                resume()
            }
        }
    }

    // MARK: - Idle Detection

    var idleThresholdSeconds: Int {
        let configured = UserDefaults.standard.integer(forKey: SettingsKey.idleThresholdSeconds)
        return configured > 0 ? configured : (60 + breakDurationSeconds)
    }

    private var idleThreshold: TimeInterval {
        TimeInterval(idleThresholdSeconds)
    }

    private func checkIdleStatus() {
        // kCGAnyInputEventType (~0) checks all input event types
        let idleTime = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let displayAssertion = hasActiveDisplaySleepAssertion()

        if idleTime >= idleThreshold && !displayAssertion {
            wasIdleSuppressedByAssertion = false
            if state == .working {
                let idleSec = Int(idleTime)
                // Restore ticks consumed during the idleThreshold window before idle was detected
                secondsBeforePause = min(workDurationSeconds, remainingSeconds + idleSec)
                let detectedIdleStart = Date().addingTimeInterval(-idleTime)
                idleStartTime = detectedIdleStart
                activityTracker.backdateIdleStart(to: detectedIdleStart)
                if !wasIdle {
                    Log.info("Idle mode entered (idle=\(idleSec)s, threshold=\(idleThresholdSeconds)s, remaining=\(remainingSeconds)s, secondsBeforePause=\(secondsBeforePause)s)")
                    wasIdle = true
                }
                state = .paused
                pauseReason = .idle
            }
        } else {
            if idleTime >= idleThreshold && displayAssertion && state == .working {
                if !wasIdleSuppressedByAssertion {
                    Log.debug("Idle suppressed by active display sleep assertion (idle=\(Int(idleTime))s, remaining=\(remainingSeconds)s)")
                    wasIdleSuppressedByAssertion = true
                }
            } else {
                wasIdleSuppressedByAssertion = false
            }

            if wasIdle {
                Log.info("Idle mode left (idle=\(Int(idleTime))s)")
                wasIdle = false
            }
            if state == .paused && pauseReason == .idle {
                resumeFromIdle()
            }
        }
    }

    private func resumeFromIdle() {
        guard state == .paused && pauseReason == .idle else { return }

        let totalIdleSeconds = idleStartTime.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        let restoredSeconds: Int
        if addIdleTimeInsteadOfReset, idleStartTime != nil {
            restoredSeconds = min(workDurationSeconds, secondsBeforePause + totalIdleSeconds)
            Log.info("Resuming from idle (add mode): base=\(secondsBeforePause)s + idle=\(totalIdleSeconds)s -> \(restoredSeconds)s")
        } else {
            restoredSeconds = workDurationSeconds
            Log.info("Resuming from idle (reset mode): idle=\(totalIdleSeconds)s, remaining \(secondsBeforePause)s -> \(restoredSeconds)s")
        }
        idleStartTime = nil

        // Check for active meeting before resuming to avoid a gap
        if pauseDuringMeetings {
            meetingDetector.check()
            if meetingDetector.isInMeeting {
                Log.info("Idle resume deferred: meeting in progress (\(meetingDetector.meetingSource ?? "unknown")) -> state=paused(meeting)")
                secondsBeforePause = restoredSeconds
                pauseReason = .meeting
                return
            }
        }

        remainingSeconds = restoredSeconds
        state = .working
    }

    private func hasActiveDisplaySleepAssertion() -> Bool {
        var assertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertions) == kIOReturnSuccess,
              let dict = assertions?.takeRetainedValue() as? [String: [[String: Any]]] else {
            return false
        }

        for (_, processAssertions) in dict {
            for assertion in processAssertions {
                if let type = assertion["AssertType"] as? String,
                   type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleep" {
                    return true
                }
            }
        }
        return false
    }

}

func formatTime(_ seconds: Int) -> String {
    let m = seconds / 60
    let s = seconds % 60
    return String(format: "%d:%02d", m, s)
}

extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
