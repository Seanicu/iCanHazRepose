import XCTest
@testable import XiMu

final class BrandTests: XCTestCase {
    func testReleaseNames() throws {
        for (tag, name, version) in [("v1.4.1", "Update", "1.4.1"), ("other", "XiMu 1.5.0", "1.5.0"),
                                     ("1.4.2", "", "1.4.2"), ("build", "息目 XiMu v1.5.1", "1.5.1"),
                                     ("test", "息目 1.5.0", "1.5.0"), ("v2.0.0-rc1", "Beta", nil)] {
            let release = GitHubRelease(tagName: tag, name: name, body: nil, prerelease: false, assets: [])
            XCTAssertEqual(release.parsedVersion, version)
        }
        let assets = ["iCHR.zip", "XiMu.zip"].map {
            GitHubAsset(name: $0, browserDownloadURL: URL(fileURLWithPath: $0), contentType: "application/zip")
        }
        XCTAssertEqual(GitHubRelease(tagName: "1.5.0", name: nil, body: nil, prerelease: false,
                                     assets: assets).updateAsset?.name, "XiMu.zip")
    }

    func testMigrationPreservesBothCopies() throws {
        let id = UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }
        let fm = FileManager.default
        let paths = ["Application Support/iCanHazRepose/daily-timeline.json",
                     "Application Support/iCanHazRepose/History/2026-12-11.json", "Logs/iCanHazRepose/app.log"]
        for path in paths {
            let file = root.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("sample".utf8).write(to: file)
        }
        defaults.set(15, forKey: "workDurationMinutes")
        try LegacyMigration.migrate(library: root, defaults: defaults,
                                    old: ["workDurationMinutes": 10, "muteSounds": true, "unknown": 1])
        XCTAssertEqual(defaults.integer(forKey: "workDurationMinutes"), 15)
        XCTAssertTrue(defaults.bool(forKey: "muteSounds"))
        XCTAssertNil(defaults.object(forKey: "unknown"))
        for path in paths {
            let file = root.appendingPathComponent(path.replacingOccurrences(of: "iCanHazRepose", with: "XiMu"))
            XCTAssertEqual(try Data(contentsOf: file), Data("sample".utf8))
            try Data("changed".utf8).write(to: file)
            try LegacyMigration.migrate(library: root, defaults: defaults, old: [:])
            XCTAssertEqual(try Data(contentsOf: file), Data("changed".utf8))
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), Data("sample".utf8))
        }
    }
}
