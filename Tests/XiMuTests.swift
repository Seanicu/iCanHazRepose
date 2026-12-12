import XCTest
@testable import XiMu

final class XiMuTests: XCTestCase {
    private let day = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600)

    func testUnlimitedSnoozeAndReset() {
        for outcome in [BreakResult.skipped, .completed, .natural] {
            var round = BreakRound()
            XCTAssertEqual(round.finish(.deferred, workSeconds: 1200), 60)
            for _ in 0..<50 {
                XCTAssertEqual(round.finish(.deferred, workSeconds: 1200), 180)
            }
            _ = round.finish(.interrupted, workSeconds: 1200)
            XCTAssertEqual(round.nextDelay, 180)
            XCTAssertEqual(round.finish(outcome, workSeconds: 1200), 1200)
            XCTAssertEqual(round.nextDelay, 60)
        }
    }

    func testStackedDeferrals() {
        var round = BreakRound()
        XCTAssertEqual(round.extend(remaining: 300), 300)
        _ = round.finish(.deferred, workSeconds: 1200)
        var remaining = 51
        for i in 1...12 {
            remaining = round.extend(remaining: remaining)
            XCTAssertEqual(remaining, 51 + 180 * i)
        }
    }

    func testCompletionRate() {
        var stats = DailyAnalysis()
        stats.counts = [.deferred: 12, .interrupted: 2, .natural: 3]
        XCTAssertNil(stats.completionRate)
        stats.counts[.completed] = 2
        stats.counts[.skipped] = 1
        XCTAssertEqual(stats.completionRate, 67)
    }

    @MainActor func testMeetingAllowList() async {
        XCTAssertEqual(MeetingDetector.name(for: "com.tencent.meeting"), "腾讯会议")
        XCTAssertEqual(MeetingDetector.name(for: "us.zoom.xos"), "Zoom")
        for other in [nil, "com.apple.Siri", "com.tencent.meeting.fake", "us.zoom.xos.other", "com.apple.FaceTime"] {
            XCTAssertNil(MeetingDetector.name(for: other))
        }
    }

    func testRotation() {
        var tip: BreakTip?
        for next in BreakTip.allCases {
            tip = BreakTip.select(previous: tip, continuous: 1200)
            XCTAssertEqual(tip, next)
        }
        XCTAssertEqual(BreakTip.select(previous: .water, continuous: 3600), .stand)
        XCTAssertNotEqual(BreakTip.select(previous: .stand, continuous: 3800), .stand)
    }

    func testOldMarkers() throws {
        let json = #"[{"timestamp":0,"skipped":true},{"timestamp":15,"skipped":false}]"#
        let old = try JSONDecoder().decode([BreakMarker].self, from: Data(json.utf8))
        XCTAssertEqual(old.map(\.result), [.skipped, .completed])
    }

    private func tempFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("daily-timeline.json")
    }

    @MainActor func testContinuousUseAndFiveResults() async throws {
        let tracker = DailyActivityTracker(file: try tempFile(), now: day)
        func time(_ s: Int) -> Date { day.addingTimeInterval(Double(s)) }
        for i in 0...100 {
            tracker.recordSample(kind: .active, at: time(i))
            if [5, 15, 25, 40].contains(i) { tracker.beginBreak(at: time(i)) }
            if i == 10 { tracker.record(.deferred, at: time(i)) }
            if i == 20 { tracker.record(.skipped, at: time(i)) }
            if i == 30 { tracker.record(.interrupted, at: time(i)) }
            if i == 60 { tracker.record(.completed, at: time(i)) }
            if i == 80 {
                tracker.backdateIdleStart(to: time(70), at: time(i))
                tracker.record(.natural, at: time(i))
            }
        }
        let stats = tracker.data.analysis(within: day...time(100), now: time(100))
        XCTAssertEqual(stats.longest, 40)
        XCTAssertEqual(stats.current, 19)
        XCTAssertEqual(stats.idle, 32)
        for result in BreakResult.allCases { XCTAssertEqual(stats.counts[result], 1) }
        tracker.recordSample(kind: .paused, at: time(101))
        tracker.recordSample(kind: .paused, at: time(110))
        let subset = tracker.data.analysis(within: time(90)...time(110), now: time(110))
        XCTAssertEqual(subset.active, 11)
        XCTAssertEqual(subset.current, 0)
        XCTAssertEqual(subset.idle, 0)
        XCTAssertTrue(subset.counts.isEmpty)
    }

    @MainActor func testRecoveryAndArchive() async throws {
        let file = try tempFile()
        let tracker = DailyActivityTracker(file: file, now: day)
        tracker.recordSample(kind: .active, at: day)
        tracker.beginBreak(at: day)
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        let reopened = DailyActivityTracker(file: file, now: next)
        XCTAssertTrue(reopened.data.breakMarkers.isEmpty)
        let history = reopened.recentDays(now: next)
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(history.first?.breakMarkers.map(\.result), [.interrupted])
        XCTAssertNil(history.first?.pendingSince)
    }
}
