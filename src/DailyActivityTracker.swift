import Foundation
import Combine

enum ActivityKind: String, Codable, Equatable, Sendable {
    case active
    case idle
    case paused
}

struct ActivitySegment: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
    var kind: ActivityKind
}

enum BreakResult: String, Codable, CaseIterable, Sendable {
    case completed, skipped, deferred, natural, interrupted

    static let visible: [Self] = [.completed, .skipped, .deferred, .natural]

    var label: String {
        switch self {
        case .completed: return L10n.isZh ? "完成" : "Done"
        case .skipped: return L10n.isZh ? "跳过" : "Skipped"
        case .deferred: return L10n.isZh ? "推迟" : "Deferred"
        case .natural: return L10n.isZh ? "自然休息" : "Natural"
        case .interrupted: return L10n.isZh ? "系统中断" : "Interrupted"
        }
    }
}

struct DailyAnalysis {
    var active: TimeInterval = 0
    var idle: TimeInterval = 0
    var longest: TimeInterval = 0
    var current: TimeInterval = 0
    var counts: [BreakResult: Int] = [:]

    var completionRate: Int? {
        let completed = counts[.completed, default: 0]
        let decided = completed + counts[.skipped, default: 0]
        guard decided > 0 else { return nil }
        return Int((100 * Double(completed) / Double(decided)).rounded())
    }

    var completionLabel: String {
        (L10n.isZh ? "完成率 " : "Completion ") + (completionRate.map { "\($0)%" } ?? "—")
    }
}

struct BreakMarker: Codable, Equatable, Sendable {
    let timestamp: Date
    let result: BreakResult

    init(timestamp: Date, result: BreakResult) {
        self.timestamp = timestamp
        self.result = result
    }

    private enum CodingKeys: String, CodingKey { case timestamp, result }
    private enum Legacy: String, CodingKey { case skipped }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try values.decode(Date.self, forKey: .timestamp)
        if let outcome = try values.decodeIfPresent(BreakResult.self, forKey: .result) {
            result = outcome
        } else {
            let old = try decoder.container(keyedBy: Legacy.self)
            result = try old.decode(Bool.self, forKey: .skipped) ? .skipped : .completed
        }
    }
}

struct DailyTimelineData: Codable, Equatable, Sendable {
    var dateString: String
    var firstActiveTime: Date?
    var segments: [ActivitySegment]
    var breakMarkers: [BreakMarker]

    var pendingSince: Date?

    func analysis(within range: ClosedRange<Date>, now: Date) -> DailyAnalysis {
        var summary = DailyAnalysis()
        for segment in segments {
            let start = max(segment.start, range.lowerBound)
            let end = min(segment.end, range.upperBound)
            guard end >= start else { continue }
            let duration = end.timeIntervalSince(start)
            switch segment.kind {
            case .active:
                summary.active += duration
                summary.longest = max(summary.longest, duration)
                if range.contains(now), now.timeIntervalSince(end) <= 15 { summary.current = duration }
            case .idle:
                summary.idle += duration
                summary.current = 0
            case .paused: summary.current = 0
            }
        }
        for marker in breakMarkers where range.contains(marker.timestamp) {
            summary.counts[marker.result, default: 0] += 1
        }
        return summary
    }

    static func empty(for dateString: String) -> DailyTimelineData {
        DailyTimelineData(
            dateString: dateString,
            firstActiveTime: nil,
            segments: [],
            breakMarkers: []
        )
    }
}

@MainActor
final class DailyActivityTracker: ObservableObject {
    @Published private(set) var data: DailyTimelineData

    private var lastSaveDate: Date = .distantPast
    private let saveInterval: TimeInterval = 60
    private let mergeGapThreshold: TimeInterval = 15

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let storageURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent(AppConstants.appName, isDirectory: true)
            .appendingPathComponent("daily-timeline.json")
    }()

    private let url: URL
    private var archiveFolder: URL { url.deletingLastPathComponent().appendingPathComponent("History") }

    init(file: URL? = nil, now: Date = Date()) {
        url = file ?? Self.storageURL
        data = Self.loadFromDisk(url) ?? .empty(for: Self.dayString(for: now))
        if let pending = data.pendingSince {
            data.pendingSince = nil
            data.breakMarkers.append(BreakMarker(timestamp: pending, result: .interrupted))
            save()
        }
        ensureCurrentDay(now)
    }

    func recentDays(now: Date = Date()) -> [DailyTimelineData] {
        (1...7).compactMap { offset in
            guard let day = Calendar.current.date(byAdding: .day, value: -offset, to: now) else { return nil }
            return Self.loadFromDisk(archiveFolder.appendingPathComponent(Self.dayString(for: day) + ".json"))
        }
    }

    // MARK: - Recording

    func recordSample(kind: ActivityKind, at now: Date = Date()) {
        ensureCurrentDay(now)

        if kind == .active && data.firstActiveTime == nil {
            data.firstActiveTime = now
        }

        var kindChanged = false
        if let lastIndex = data.segments.indices.last {
            let last = data.segments[lastIndex]
            let gap = now.timeIntervalSince(last.end)
            if gap >= 0 && gap <= mergeGapThreshold {
                if last.kind == kind {
                    data.segments[lastIndex].end = now
                } else {
                    data.segments[lastIndex].end = now
                    data.segments.append(ActivitySegment(start: now, end: now, kind: kind))
                    kindChanged = true
                }
            } else if gap > mergeGapThreshold {
                data.segments.append(ActivitySegment(start: now, end: now, kind: kind))
                kindChanged = true
            }
        } else {
            data.segments.append(ActivitySegment(start: now, end: now, kind: kind))
            kindChanged = true
        }

        if kindChanged || now.timeIntervalSince(lastSaveDate) >= saveInterval {
            save()
        }
    }

    /// Retroactively marks `[idleStart, now]` as `.idle` when idle is detected after the threshold elapses.
    func backdateIdleStart(to idleStart: Date, at now: Date = Date()) {
        ensureCurrentDay(now)
        let startOfDay = Calendar.current.startOfDay(for: now)
        let clampedStart = max(startOfDay, min(idleStart, now))

        // Trim or remove segments that extend past clampedStart
        var updated: [ActivitySegment] = []
        updated.reserveCapacity(data.segments.count + 1)
        for segment in data.segments {
            if segment.end <= clampedStart {
                updated.append(segment)
            } else if segment.start < clampedStart {
                var trimmed = segment
                trimmed.end = clampedStart
                updated.append(trimmed)
            }
        }

        if let lastIndex = updated.indices.last,
           updated[lastIndex].kind == .idle,
           clampedStart.timeIntervalSince(updated[lastIndex].end) <= mergeGapThreshold {
            updated[lastIndex].end = now
        } else {
            updated.append(ActivitySegment(start: clampedStart, end: now, kind: .idle))
        }

        data.segments = updated
        save()
    }

    func beginBreak(at now: Date = Date()) {
        ensureCurrentDay(now)
        data.pendingSince = now
        save()
    }

    func record(_ result: BreakResult, at now: Date = Date()) {
        let start = data.pendingSince
        data.pendingSince = nil
        ensureCurrentDay(now)
        data.breakMarkers.append(BreakMarker(timestamp: now, result: result))
        if result == .completed, let start {
            backdateIdleStart(to: start, at: now)
        } else {
            save()
        }
    }

    // MARK: - Queries

    func timeRange(startHour: Int, endHour: Int, now: Date = Date()) -> (start: Date, end: Date, isAutoStart: Bool) {
        ensureCurrentDay(now)
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: now)
        let endOfDay = startOfDay.addingTimeInterval(24 * 3600)

        let isAutoStart = startHour < 0
        let startDate: Date
        if isAutoStart {
            startDate = min(data.firstActiveTime ?? now, data.breakMarkers.first?.timestamp ?? now)
        } else {
            let clampedStartHour = startHour.clamped(to: 0...23)
            startDate = calendar.date(byAdding: .hour, value: clampedStartHour, to: startOfDay) ?? startOfDay
        }

        let clampedEndHour = endHour.clamped(to: 1...24)
        var endDate = calendar.date(byAdding: .hour, value: clampedEndHour, to: startOfDay) ?? endOfDay

        if endDate <= startDate {
            endDate = min(endOfDay, max(startDate.addingTimeInterval(3600), now.addingTimeInterval(1800)))
            if endDate <= startDate {
                endDate = startDate.addingTimeInterval(3600)
            }
        }

        return (startDate, endDate, isAutoStart)
    }

    // MARK: - Persistence

    func save() {
        lastSaveDate = Date()
        write(to: url)
    }

    private func write(to url: URL) {
        do {
            let dir = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let encoded = try encoder.encode(data)
            try encoded.write(to: url, options: .atomic)
        } catch {
            Log.warn("Failed to save daily timeline: \(error.localizedDescription)")
        }
    }

    private static func loadFromDisk(_ url: URL) -> DailyTimelineData? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let raw = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(DailyTimelineData.self, from: raw)
        } catch {
            Log.warn("Failed to load daily timeline: \(error.localizedDescription)")
            return nil
        }
    }

    private func ensureCurrentDay(_ now: Date) {
        let today = Self.dayString(for: now)
        if data.dateString != today {
            let pending = data.pendingSince
            data.pendingSince = nil
            write(to: archiveFolder.appendingPathComponent(data.dateString + ".json"))
            data = .empty(for: today)
            data.pendingSince = pending.map { _ in Calendar.current.startOfDay(for: now) }
            save()
        }
    }

    private static func dayString(for date: Date) -> String {
        dayFormatter.string(from: date)
    }
}
