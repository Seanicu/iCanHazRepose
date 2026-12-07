import Foundation
import Combine

enum ActivityKind: String, Codable, Equatable, Sendable {
    case active
    case idle
}

struct ActivitySegment: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
    var kind: ActivityKind
}

struct BreakMarker: Codable, Equatable, Sendable {
    let timestamp: Date
    var skipped: Bool
}

struct DailyTimelineData: Codable, Equatable, Sendable {
    var dateString: String
    var firstActiveTime: Date?
    var segments: [ActivitySegment]
    var breakMarkers: [BreakMarker]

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

    init() {
        let today = Self.dayString(for: Date())
        if let loaded = Self.loadFromDisk(), loaded.dateString == today {
            self.data = loaded
        } else {
            self.data = .empty(for: today)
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

    /// Records a system sleep period as `.idle`.
    func recordIdleInterval(from start: Date, to end: Date) {
        guard end > start else { return }
        ensureCurrentDay(end)
        let startOfDay = Calendar.current.startOfDay(for: end)
        let clampedStart = max(startOfDay, start)
        guard end > clampedStart else { return }

        if let lastIndex = data.segments.indices.last,
           data.segments[lastIndex].kind == .idle,
           clampedStart.timeIntervalSince(data.segments[lastIndex].end) <= mergeGapThreshold {
            data.segments[lastIndex].end = max(data.segments[lastIndex].end, end)
        } else {
            data.segments.append(ActivitySegment(start: clampedStart, end: end, kind: .idle))
        }
        save()
    }

    func recordBreakTriggered(at timestamp: Date = Date()) {
        ensureCurrentDay(timestamp)
        data.breakMarkers.append(BreakMarker(timestamp: timestamp, skipped: false))
        save()
    }

    func markLastBreakSkipped(at now: Date = Date()) {
        ensureCurrentDay(now)
        if let lastIndex = data.breakMarkers.indices.last,
           now.timeIntervalSince(data.breakMarkers[lastIndex].timestamp) <= 900 {
            data.breakMarkers[lastIndex].skipped = true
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
            startDate = data.firstActiveTime ?? now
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

    func totals(within range: ClosedRange<Date>) -> (activeSeconds: TimeInterval, idleSeconds: TimeInterval, breakCount: Int) {
        var active: TimeInterval = 0
        var idle: TimeInterval = 0

        for segment in data.segments {
            let clippedStart = max(segment.start, range.lowerBound)
            let clippedEnd = min(segment.end, range.upperBound)
            let duration = clippedEnd.timeIntervalSince(clippedStart)
            guard duration > 0 else { continue }
            switch segment.kind {
            case .active: active += duration
            case .idle: idle += duration
            }
        }

        let breaks = data.breakMarkers.reduce(into: 0) { count, marker in
            if range.contains(marker.timestamp) {
                count += 1
            }
        }

        return (active, idle, breaks)
    }

    // MARK: - Persistence

    func save() {
        lastSaveDate = Date()
        let url = Self.storageURL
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

    private static func loadFromDisk() -> DailyTimelineData? {
        let url = storageURL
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
            data = .empty(for: today)
        }
    }

    private static func dayString(for date: Date) -> String {
        dayFormatter.string(from: date)
    }
}
