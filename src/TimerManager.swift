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
    private var idleRecovery = IdleRecovery()
    private var idleEligibleSince = Date() {
        didSet { idleRecovery = IdleRecovery() }
    }
    private var wasInMeeting: Bool = false
    private var wasIdle: Bool = false
    @Published private(set) var displayInUse = false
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
    let activityTracker: DailyActivityTracker
    private let postMeetingBreakDelay = 30
    private var round = BreakRound()
    private var lastTip: BreakTip?
    var tip: BreakTip { lastTip ?? .distance }
    var nextDelayMinutes: Int { round.nextDelay / 60 }
    var isDeferred: Bool { round.deferrals > 0 }
    let breakGracePeriod: TimeInterval = 3.0
    let warningThresholdSeconds = 30

    var isInBreakWarning: Bool {
        state == .working && !isInMeeting && remainingSeconds > 0 && remainingSeconds <= warningThresholdSeconds
    }


    // Activity to prevent App Nap
    private var activity: NSObjectProtocol?

    var workDurationSeconds: Int {
        UserDefaults.standard.integer(forKey: SettingsKey.workDurationMinutes).clamped(to: 1...120) * 60
    }

    var breakDurationSeconds: Int {
        let val = UserDefaults.standard.integer(forKey: SettingsKey.breakDurationSeconds)
        return Self.validBreakSeconds(val)
    }

    static func validBreakSeconds(_ value: Int) -> Int { value.clamped(to: 5...600) }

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

    var isInMeeting: Bool { pauseDuringMeetings && meetingDetector.isInMeeting }

    init(tracker: DailyActivityTracker? = nil, startTimer: Bool = true) {
        activityTracker = tracker ?? DailyActivityTracker()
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
        guard startTimer else { return }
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
        if state == .onBreak { finishBreak(.interrupted) }
        sleepStartTime = Date()
        Log.info("System going to sleep (state=\(stateDescription), remaining=\(remainingSeconds)s)")
    }

    private func handleWake() {
        justWokeUp = true
        idleEligibleSince = Date()
        let sleptSeconds: Int
        let now = Date()
        if let sleepStart = sleepStartTime {
            sleptSeconds = max(0, Int(now.timeIntervalSince(sleepStart)))
            activityTracker.backdateIdleStart(to: sleepStart, at: now)
            sleepStartTime = nil
        } else {
            return
        }

        if sleptSeconds < breakDurationSeconds { return }
        if state == .working || currentPauseReason == .breakPending {
            activityTracker.record(.natural, at: now)
            round = BreakRound()
            if currentPauseReason == .breakPending { start() }
        }
        switch state {
        case .working:
            let previous = remainingSeconds
            if addIdleTimeInsteadOfReset {
                let updated = IdleRecovery.add(to: remainingSeconds, idle: sleptSeconds, work: workDurationSeconds)
                Log.info("Timer recovered after system wake (slept=\(sleptSeconds)s, remaining \(previous)s -> \(updated)s)")
                remainingSeconds = updated
            } else {
                round = BreakRound()
                Log.info("Timer restarted after system wake (slept=\(sleptSeconds)s, remaining \(previous)s -> \(workDurationSeconds)s)")
                remainingSeconds = workDurationSeconds
            }
        case .onBreak:
            finishBreak(.interrupted)
        case .paused:
            Log.info("System woke while paused (state=\(stateDescription), slept=\(sleptSeconds)s, secondsBeforePause=\(secondsBeforePause)s)")
        }
    }

    func start() {
        if state == .onBreak { finishBreak(.interrupted) }
        round = BreakRound()
        idleEligibleSince = Date()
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
        idleEligibleSince = Date()
        Log.info("Timer resumed by user")
        idleStartTime = nil
        wasIdle = false
        remainingSeconds = secondsBeforePause
        state = .working
        pauseReason = .manual
    }

    func skipBreak() {
        guard UserDefaults.standard.bool(forKey: SettingsKey.allowSkipBreak) else { return }
        finishBreak(.skipped)
    }

    func deferBreak() { finishBreak(.deferred) }

    func extendDeferral() {
        guard state == .working, isDeferred else { return }
        remainingSeconds = round.extend(remaining: remainingSeconds)
        idleEligibleSince = Date()
        activityTracker.record(.deferred)
    }

    func terminate() {
        if state == .onBreak { finishBreak(.interrupted) }
        activityTracker.save()
    }

    private func finishBreak(_ result: BreakResult) {
        guard state == .onBreak else { return }
        activityTracker.record(result)
        idleEligibleSince = Date()
        idleStartTime = nil
        wasIdle = false
        remainingSeconds = round.finish(result, workSeconds: workDurationSeconds)
        state = .working
        Log.info("Break closed: \(result.rawValue), next in \(remainingSeconds)s")
        if result == .completed {
            if !muteSounds { NSSound(named: "Blow")?.play() }
            overlayManager.dismissWithAnimation()
        } else {
            overlayManager.dismissOverlay()
        }
    }

    func togglePause() {
        if state == .working {
            pause()
        } else if currentPauseReason == .idle {
            resumeFromIdle()
        } else if state == .paused && pauseReason != .breakPending {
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
        guard !enabled else { return }
        idleEligibleSince = Date()
        wasInMeeting = false
        guard state == .paused else { return }
        switch pauseReason {
        case .breakPending:
            Log.info("Pause During Meetings disabled while in meeting pause — resuming")
            remainingSeconds = postMeetingBreakDelay
            state = .working
            pauseReason = .manual
        default:
            break
        }
    }

    // Called when the user toggles "Pause When Idle".
    func pauseWhenIdleSettingChanged(enabled: Bool) {
        idleEligibleSince = Date()
        displayInUse = false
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
        guard sleepStartTime == nil else { return }
        tickCount += 1

        let now = Date()
        let initialState = state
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
            if pauseWhenIdle && !isInMeeting { checkIdleStatus() }
            else if displayInUse { displayInUse = false }
        }

        // Record daily timeline activity sample
        // Only a completed overlay is credited as rest, retroactively.
        let currentActivityKind: ActivityKind
        switch currentPauseReason {
        case .manual: currentActivityKind = .paused
        case .idle: currentActivityKind = .idle
        default: currentActivityKind = .active
        }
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
            guard initialState == .working else { return }
            if pauseWhenIdle && !isInMeeting { idleRecovery.noteDebit(at: now) }
            remainingSeconds -= 1
            if remainingSeconds <= 0 {
                startBreak()
            }

        case .onBreak:
            let elapsed = Date().timeIntervalSince(breakStartTime)
            if elapsed >= breakGracePeriod {
                remainingSeconds -= 1
                if remainingSeconds <= 0 {
                    finishBreak(.completed)
                }
            }
        }
    }

    // MARK: - Fullscreen Detection

    private func fullscreenScreen() -> NSScreen? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]],
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let primary = NSScreen.screens.first else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 0) > 0.5,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 80, rect.height > 80 else { return nil }
            return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let screens = NSScreen.screens
        guard let index = DisplayPolicy.fullscreenIndex(windows: frames, screens: screens.map(\.frame),
                                                       focused: NSScreen.main?.frame) else { return nil }
        return screens[index]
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
        let continuous = activityTracker.data.segments.last.map {
            $0.kind == .active ? breakStartTime.timeIntervalSince($0.start) : 0
        } ?? 0
        lastTip = BreakTip.select(previous: lastTip, continuous: continuous)
        activityTracker.beginBreak(at: breakStartTime)

        let fullscreen = fullscreenScreen()
        let screenCount = NSScreen.screens.count
        let hasMainScreen = NSScreen.main != nil
        if let fullscreen {
            overlayManager.showCompactBreakOverlay(timerManager: self, on: fullscreen)
            Log.info("Break overlay triggered: compact overlay (fullscreen detected, duration=\(breakDurationSeconds)s, screens=\(screenCount), hasMain=\(hasMainScreen), manual=\(ignoreMeeting))")
        } else {
            overlayManager.showBreakOverlay(timerManager: self)
            Log.info("Break overlay triggered: full overlay (duration=\(breakDurationSeconds)s, screens=\(screenCount), hasMain=\(hasMainScreen), manual=\(ignoreMeeting))")
        }

        if !muteSounds { NSSound(named: "Glass")?.play() }
    }

    private func checkMeetingStatus() {
        meetingDetector.check()

        if meetingDetector.isInMeeting {
            if currentPauseReason == .idle { resumeFromIdle() }
            if !wasInMeeting {
                Log.info("Meeting mode entered (\(meetingDetector.meetingSource ?? "unknown"), state=\(stateDescription), remaining=\(remainingSeconds)s)")
                wasInMeeting = true
            }
            // Timer keeps running during meetings when working — no pause
            if state == .onBreak {
                finishBreak(.interrupted)
                state = .paused
                pauseReason = .breakPending
            }
        } else {
            if wasInMeeting || currentPauseReason == .breakPending {
                idleEligibleSince = Date()
                Log.info("Meeting mode left (state=\(stateDescription), remaining=\(remainingSeconds)s)")
                wasInMeeting = false
            }
            if state == .paused && pauseReason == .breakPending {
                // Meeting ended with break pending — short countdown then break
                Log.info("Pending break scheduled in \(postMeetingBreakDelay)s after meeting ended")
                remainingSeconds = postMeetingBreakDelay
                state = .working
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
        let now = Date()
        let idleTime = min(now.timeIntervalSince(idleEligibleSince),
                           CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!))
        let displayAssertion = hasActiveDisplaySleepAssertion()
        if displayInUse != displayAssertion {
            displayInUse = displayAssertion
            Log.info("Foreground display assertion: \(displayAssertion)")
        }
        if displayAssertion { idleEligibleSince = now }

        if idleTime >= idleThreshold && !displayAssertion {
            if state == .working {
                let idleSec = Int(idleTime)
                let detectedIdleStart = now.addingTimeInterval(-idleTime)
                // Undo only actual debits. Credit elapsed rest separately when the user returns.
                secondsBeforePause = idleRecovery.beforeIdle(remaining: remainingSeconds, since: detectedIdleStart)
                idleStartTime = detectedIdleStart
                activityTracker.backdateIdleStart(to: detectedIdleStart, at: now)
                activityTracker.record(.natural, at: now)
                round = BreakRound()
                if !wasIdle {
                    Log.info("Idle mode entered (idle=\(idleSec)s, threshold=\(idleThresholdSeconds)s, remaining=\(remainingSeconds)s, secondsBeforePause=\(secondsBeforePause)s)")
                    wasIdle = true
                }
                state = .paused
                pauseReason = .idle
            }
        } else {
            if wasIdle {
                Log.info("Idle mode left (idle=\(Int(idleTime))s)")
                wasIdle = false
            }
            if state == .paused && pauseReason == .idle {
                resumeFromIdle(at: displayAssertion ? now : now.addingTimeInterval(-idleTime))
            }
        }
    }

    private func resumeFromIdle(at end: Date = Date()) {
        guard state == .paused && pauseReason == .idle else { return }

        let totalIdleSeconds = idleStartTime.map { max(0, Int(end.timeIntervalSince($0))) } ?? 0
        let restoredSeconds: Int
        if addIdleTimeInsteadOfReset, idleStartTime != nil {
            restoredSeconds = IdleRecovery.add(to: secondsBeforePause, idle: totalIdleSeconds, work: workDurationSeconds)
            Log.info("Resuming from idle (add mode): base=\(secondsBeforePause)s + idle=\(totalIdleSeconds)s -> \(restoredSeconds)s")
        } else {
            restoredSeconds = workDurationSeconds
            Log.info("Resuming from idle (reset mode): idle=\(totalIdleSeconds)s, remaining \(secondsBeforePause)s -> \(restoredSeconds)s")
        }
        idleStartTime = nil

        idleEligibleSince = Date()
        wasIdle = false
        remainingSeconds = restoredSeconds
        state = .working
    }

    private func hasActiveDisplaySleepAssertion() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let path = front.bundleURL?.path else { return false }
        var assertions: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertions) == kIOReturnSuccess,
              let groups = assertions?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        for (id, records) in groups where DisplayPolicy.preventsSleep(records) {
            if id.int32Value == front.processIdentifier { return true }
            // Browsers and players may own the assertion through an embedded helper.
            if let child = NSRunningApplication(processIdentifier: id.int32Value)?.executableURL?.path,
               child.hasPrefix(path + "/Contents/") { return true }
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
