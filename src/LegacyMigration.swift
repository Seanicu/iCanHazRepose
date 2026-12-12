import Foundation

enum LegacyMigration {
    private static let marker = "migratedFromReposeV1"
    private static let settings = [
        SettingsKey.workDurationMinutes, SettingsKey.breakDurationSeconds,
        SettingsKey.idleThresholdSeconds, SettingsKey.pauseDuringMeetings,
        SettingsKey.allowSkipBreak, SettingsKey.muteSounds, SettingsKey.pauseWhenIdle,
        SettingsKey.addIdleTimeInsteadOfReset, SettingsKey.appLanguage,
        SettingsKey.hideMenuBarTimer, SettingsKey.timelineStartHour, SettingsKey.timelineEndHour
    ]

    static func run() throws {
        let library = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        let defaults = UserDefaults.standard
        try migrate(library: library, defaults: defaults,
                    old: defaults.persistentDomain(forName: "wtf.d7.icanhazrepose") ?? [:])
    }

    static func migrate(library: URL, defaults: UserDefaults, old: [String: Any]) throws {
        guard !defaults.bool(forKey: marker) else { return }
        for key in settings where defaults.object(forKey: key) == nil {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
        let fm = FileManager.default
        for folder in ["Application Support", "Logs"] {
            let base = library.appendingPathComponent(folder)
            let source = base.appendingPathComponent("iCanHazRepose")
            let target = base.appendingPathComponent(AppConstants.appName)
            guard fm.fileExists(atPath: source.path) else { continue }
            let files = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
            for file in files {
                let name = file.lastPathComponent
                if folder == "Logs" {
                    guard name == "app.log" || name.hasPrefix("app.log.") else { continue }
                } else if name != "daily-timeline.json" && name != "History" { continue }
                let destination = target.appendingPathComponent(name)
                guard !fm.fileExists(atPath: destination.path) else { continue }
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                let stage = target.appendingPathComponent(UUID().uuidString)
                try fm.copyItem(at: file, to: stage)
                try fm.moveItem(at: stage, to: destination)
            }
        }
        defaults.set(true, forKey: marker)
    }
}
