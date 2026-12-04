import Foundation
import os

/// Persistent file + stdout logger.
/// Writes timestamped log lines to `~/Library/Logs/iCanHazRepose/app.log`
/// with automatic size-based rotation, and mirrors output to stdout.
enum Log {
    enum Level: String {
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    private static let queue = DispatchQueue(label: "wtf.d7.icanhazrepose.log", qos: .utility)
    private static let osLogger = Logger(subsystem: "wtf.d7.icanhazrepose", category: "app")
    private static let maxFileSizeBytes: UInt64 = 5 * 1024 * 1024 // 5 MB

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    static let logDirectoryURL: URL = {
        let libraryURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        return libraryURL
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(AppConstants.appName, isDirectory: true)
    }()

    static let logFileURL: URL = logDirectoryURL.appendingPathComponent("app.log")
    private static let rotatedLogFileURL: URL = logDirectoryURL.appendingPathComponent("app.log.1")

    static func debug(_ message: String) {
        log(.debug, message)
    }

    static func info(_ message: String) {
        log(.info, message)
    }

    static func warn(_ message: String) {
        log(.warn, message)
    }

    static func error(_ message: String) {
        log(.error, message)
    }

    /// Blocks briefly until all queued log writes have been flushed to disk.
    static func flush() {
        queue.sync {}
    }

    /// Ensures the log directory and log file exist before opening in Finder/Console.
    static func ensureLogFileExists() {
        queue.sync {
            prepareLogFileLocked()
        }
    }

    // MARK: - Private

    private static func log(_ level: Level, _ message: String) {
        let now = Date()
        print("[\(AppConstants.appShortName)] [\(level.rawValue)] \(message)")

        switch level {
        case .debug: osLogger.debug("\(message, privacy: .public)")
        case .info:  osLogger.info("\(message, privacy: .public)")
        case .warn:  osLogger.warning("\(message, privacy: .public)")
        case .error: osLogger.error("\(message, privacy: .public)")
        }

        queue.async {
            let timestamp = timestampFormatter.string(from: now)
            let line = "\(timestamp) [\(level.rawValue)] \(message)\n"
            writeLineLocked(line)
        }
    }

    private static func prepareLogFileLocked() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: logDirectoryURL.path) {
            try? fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(atPath: logFileURL.path, contents: nil)
        }
    }

    private static func rotateIfNeededLocked() {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
              let fileSize = attrs[.size] as? UInt64,
              fileSize >= maxFileSizeBytes else {
            return
        }

        try? fm.removeItem(at: rotatedLogFileURL)
        try? fm.moveItem(at: logFileURL, to: rotatedLogFileURL)
        fm.createFile(atPath: logFileURL.path, contents: nil)
    }

    private static func writeLineLocked(_ line: String) {
        prepareLogFileLocked()
        rotateIfNeededLocked()

        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logFileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }
}
