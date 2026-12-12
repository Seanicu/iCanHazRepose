import Foundation

struct BreakRound {
    private(set) var deferrals = 0
    var nextDelay: Int { deferrals == 0 ? 60 : 180 }

    mutating func extend(remaining: Int) -> Int {
        guard deferrals > 0 else { return remaining }
        deferrals += 1
        return remaining + nextDelay
    }

    mutating func finish(_ result: BreakResult, workSeconds: Int) -> Int {
        if result == .deferred {
            let delay = nextDelay
            deferrals += 1
            return delay
        }
        if result != .interrupted { deferrals = 0 }
        return workSeconds
    }
}

enum BreakTip: CaseIterable {
    case distance, blink, water, shoulders, stand

    static func select(previous: BreakTip?, continuous: TimeInterval) -> BreakTip {
        if continuous >= 3600 && previous != .stand { return .stand }
        guard let previous, let index = allCases.firstIndex(of: previous) else { return .distance }
        return allCases[(index + 1) % allCases.count]
    }

    var text: (title: String, subtitle: String) {
        switch self {
        case .distance: return L10n.isZh ? ("看看远处", "把目光移向窗外，找一处远景") : ("Look into the distance", "Find a distant view beyond your screen.")
        case .blink: return L10n.isZh ? ("让眼睛歇一会儿", "轻轻闭眼，再慢慢眨几次眼") : ("Rest your eyes", "Close your eyes, then blink slowly.")
        case .water: return L10n.isZh ? ("喝口水吧", "放下鼠标，拿起手边的水杯") : ("Take a sip", "Let go of the mouse and reach for water.")
        case .shoulders: return L10n.isZh ? ("放松肩膀", "双手离开键盘，让肩膀自然垂下") : ("Relax your shoulders", "Rest your hands and let your shoulders drop.")
        case .stand: return L10n.isZh ? ("起来走走", "离开座位，去窗边看一看") : ("Take a short walk", "Step away and look out the window.")
        }
    }
}

struct IdleRecovery {
    // Automatic threshold maxes out at 660 s. Keep an extra polling interval.
    private var debits: [Date] = []
    mutating func noteDebit(at now: Date) {
        debits.append(now)
        if debits.count > 670 { debits.removeFirst() }
    }

    func beforeIdle(remaining: Int, since start: Date) -> Int {
        remaining + debits.reversed().prefix { $0 > start }.count
    }

    static func add(to beforeIdle: Int, idle: Int, work: Int) -> Int {
        // Never shorten a stack of snoozes that already exceeds a work period.
        max(beforeIdle, min(work, beforeIdle + idle))
    }
}

enum DisplayPolicy {
    static func preventsSleep(_ records: [[String: Any]]) -> Bool {
        records.contains { record in
            guard let type = record["AssertType"] as? String,
                  (record["AssertLevel"] as? NSNumber)?.intValue != 0 else { return false }
            return type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleep"
        }
    }

    static func fullscreenIndex(windows: [CGRect], screens: [CGRect], focused: CGRect?) -> Int? {
        // Use only the first normal window on the active screen.
        guard let window = windows.first(where: { rect in
            focused?.contains(CGPoint(x: rect.midX, y: rect.midY)) ?? true
        }) else { return nil }
        return screens.firstIndex { frame in
            abs(window.minX - frame.minX) < 2 && abs(window.minY - frame.minY) < 2 &&
            abs(window.width - frame.width) < 2 && abs(window.height - frame.height) < 2
        }
    }
}
