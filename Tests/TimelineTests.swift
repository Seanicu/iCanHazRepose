import SwiftUI
import XCTest
@testable import XiMu

final class TimelineTests: XCTestCase {
    @MainActor func testMenuSize() async throws {
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
        let end = start.addingTimeInterval(15 * 3600)
        let now = start.addingTimeInterval(5 * 3600)
        var data = DailyTimelineData.empty(for: "sample")
        for i in 0...9 {
            let time = start.addingTimeInterval(Double(i * 1800))
            let stop = time.addingTimeInterval(1650)
            data.segments.append(ActivitySegment(start: time, end: stop, kind: .active))
            data.segments.append(ActivitySegment(start: stop, end: time.addingTimeInterval(1800), kind: .idle))
            data.breakMarkers.append(BreakMarker(timestamp: stop, result: BreakResult.allCases[i % 5]))
        }
        let summary = data.analysis(within: start...end, now: now)
        let view = TimelineMenuView(data: data, startDate: start, endDate: end, isAutoStart: true,
                                    summary: summary, now: now)
        let renderer = ImageRenderer(content: view.background(Color.white).environment(\.colorScheme, .light))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, 472)
        XCTAssertLessThan(image.height, 190)
        if let output = ProcessInfo.processInfo.environment["REPOSE_PREVIEW"] {
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try png?.write(to: URL(fileURLWithPath: output))
        }
    }
}
