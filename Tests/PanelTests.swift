import SwiftUI
import XCTest
@testable import XiMu

final class PanelTests: XCTestCase {
    @MainActor func testTenMinutes() async {
        XCTAssertEqual(TimerManager.validBreakSeconds(600), 600)
        XCTAssertEqual(formatTime(TimerManager.validBreakSeconds(600)), "10:00")
    }

    func testIdleRecovery() {
        let start = Date()
        var recovery = IdleRecovery()
        for second in -15...90 where !(30...39).contains(second) {
            recovery.noteDebit(at: start.addingTimeInterval(Double(second)))
        }
        let base = recovery.beforeIdle(remaining: 520, since: start)
        XCTAssertEqual(base, 600)
        XCTAssertEqual(IdleRecovery.add(to: base, idle: 180, work: 1200), 780)
        XCTAssertEqual(IdleRecovery.add(to: 600, idle: 180, work: 1200), 780)
        XCTAssertEqual(IdleRecovery.add(to: 1150, idle: 120, work: 1200), 1200)
        XCTAssertEqual(IdleRecovery.add(to: 1350, idle: 120, work: 1200), 1350)
    }

    func testDisplays() {
        let first = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let second = first.offsetBy(dx: 1920, dy: 150)
        let small = first.insetBy(dx: 100, dy: 100)
        let screens = [first, second]
        XCTAssertNil(DisplayPolicy.fullscreenIndex(windows: [second, small, first], screens: screens, focused: first))
        XCTAssertEqual(DisplayPolicy.fullscreenIndex(windows: [small, second], screens: screens, focused: second), 1)
        XCTAssertTrue(DisplayPolicy.preventsSleep([["AssertType": "PreventUserIdleDisplaySleep", "AssertLevel": 255]]))
        XCTAssertFalse(DisplayPolicy.preventsSleep([["AssertType": "PreventUserIdleSystemSleep"]]))
        XCTAssertFalse(DisplayPolicy.preventsSleep([["AssertType": "NoDisplaySleep", "AssertLevel": 0]]))
    }

    @MainActor func testNativeMenuExpansion() async throws {
        guard let folder = ProcessInfo.processInfo.environment["XIMU_UI_TEST"] else { throw XCTSkip("Requires a macOS window session") }
        _ = NSApplication.shared
        let base = URL(fileURLWithPath: folder)
        let tracker = DailyActivityTracker(file: base.appendingPathComponent("sample.json"))
        let timer = TimerManager(tracker: tracker, startTimer: false)
        let now = Date()
        for i in 0...900 {
            tracker.recordSample(kind: .active, at: now.addingTimeInterval(Double(i - 900)))
        }
        let controller = StatusMenu(timer: timer, about: {}, openLog: {}, quit: {})
        let menu = controller.menu
        let disclosure = try XCTUnwrap(menu.items.compactMap { $0.view as? NSButton }.first)
        let work = try XCTUnwrap(menu.item(withTitle: L10n.workInterval))
        XCTAssertTrue(work.isHidden)
        for title in [L10n.pauseTimer, L10n.restartTimer, L10n.takeBreakNow] {
            let row = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertNil(row.view)
            XCTAssertNotNil(row.action)
        }
        for row in menu.items {
            for choice in row.submenu?.items ?? [] { XCTAssertNil(choice.submenu) }
        }
        var sizes = [NSSize]()
        var menuWidths = [CGFloat]()
        var topSections = [Data]()
        let check = Timer(timeInterval: 0.25, repeats: true) { tick in
            MainActor.assumeIsolated {
                let menu = controller.menu
                guard let work = menu.item(withTitle: L10n.workInterval) else {
                    XCTFail("Missing work menu")
                    menu.cancelTracking()
                    return
                }
                let index = sizes.count
                XCTAssertTrue(controller.isOpen)
                XCTAssertNotNil(disclosure.window)
                let size = disclosure.window?.frame.size ?? .zero
                print("XiMu panel", index, size, "views", menu.items.compactMap { $0.view?.frame }, "menu", menu.size, "settings", !work.isHidden)
                sizes.append(size)
                menuWidths.append(menu.size.width)
                if let view = disclosure.window?.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    // Compare fixed rows only. The live timeline hairline can move between frames.
                    if let image = rep.cgImage {
                        let scale = CGFloat(image.height) / size.height
                        var rows = Data()
                        for band in [0..<50, 70..<220] {
                            let rect = CGRect(x: 0, y: CGFloat(band.lowerBound) * scale,
                                              width: CGFloat(image.width), height: CGFloat(band.count) * scale)
                            guard let crop = image.cropping(to: rect),
                                  let pixels = NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:])
                            else { XCTFail("Could not capture static menu rows"); continue }
                            rows.append(pixels)
                        }
                        topSections.append(rows)
                    }
                    let preview = NSImage(size: size, flipped: false) { rect in
                        NSColor.windowBackgroundColor.setFill()
                        rect.fill()
                        NSImage(cgImage: rep.cgImage!, size: size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
                        return true
                    }
                    if let data = preview.tiffRepresentation {
                        try? NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])?.write(to: base.appendingPathComponent("native-\(index).png"))
                    }
                }
                XCTAssertEqual(work.isHidden, index != 1)
                if index == 1 {
                    XCTAssertEqual(work.submenu?.items.first(where: { $0.state == .on })?.tag, timer.workDurationSeconds / 60)
                    XCTAssertTrue(work.submenu?.items.allSatisfy { $0.action != nil } == true)
                }
                if index < 2 {
                    disclosure.performClick(nil)
                } else {
                    tick.invalidate()
                    menu.cancelTracking()
                }
            }
        }
        RunLoop.main.add(check, forMode: .common)
        defer { check.invalidate() }
        let screen = try XCTUnwrap(NSScreen.main)
        menu.popUp(positioning: nil, at: NSPoint(x: screen.frame.midX, y: screen.visibleFrame.maxY - 40), in: nil)
        XCTAssertEqual(sizes.count, 3)
        guard sizes.count == 3 else { return }
        XCTAssertGreaterThan(sizes[1].height, sizes[0].height + 200)
        XCTAssertEqual(sizes[0], sizes[2])
        XCTAssertEqual(Set(menuWidths).count, 1)
        XCTAssertEqual(topSections.count, 3)
        XCTAssertEqual(Set(topSections).count, 1)
        XCTAssertLessThan(sizes[0].width, 330)
    }

    @MainActor func testIndependentWindow() async throws {
        guard ProcessInfo.processInfo.environment["XIMU_UI_TEST"] != nil else { throw XCTSkip("Requires a macOS window session") }
        _ = NSApplication.shared
        let info = UpdateInfo(version: "1.5.0", releaseTitle: "XiMu", changelog: "Test", downloadURL: URL(fileURLWithPath: "/dev/null"))
        for index in 0...2 {
            let controller = UpdateDialogViewController(updateInfo: info, onUpdate: {}, onSkip: {})
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            let stack = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSStackView }.first)
            let buttons = stack.arrangedSubviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 3)
            guard buttons.count == 3 else { return }
            buttons[index].performClick(nil)
            XCTAssertFalse(window.isVisible)
        }
    }
}
