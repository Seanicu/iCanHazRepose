import AppKit
import CoreAudio

@MainActor
final class MeetingDetector {
    private(set) var meetingSource: String?
    var isInMeeting: Bool { meetingSource != nil }

    static func name(for identifier: String?) -> String? {
        switch identifier?.lowercased() {
        case "com.tencent.meeting": return "腾讯会议"
        case "us.zoom.xos": return "Zoom"
        default: return nil
        }
    }

    func check() {
        meetingSource = nil
        let clients = NSWorkspace.shared.runningApplications.filter { Self.name(for: $0.bundleIdentifier) != nil }
        guard !clients.isEmpty else { return }
        guard #available(macOS 14.2, *) else {
            meetingSource = Self.name(for: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            return
        }
        for process in processes() {
            // Output also covers listening with the microphone muted.
            guard value(process, kAudioProcessPropertyIsRunningInput) == 1 ||
                    value(process, kAudioProcessPropertyIsRunningOutput) == 1,
                  let pid = value(process, kAudioProcessPropertyPID) else { continue }
            let processID = pid_t(bitPattern: pid)
            let executable = NSRunningApplication(processIdentifier: processID)?.executableURL?.path
            for client in clients {
                let nested = client.bundleURL.map { executable?.hasPrefix($0.path + "/Contents/") == true } ?? false
                if processID == client.processIdentifier || nested {
                    meetingSource = Self.name(for: client.bundleIdentifier)
                    return
                }
            }
        }
    }

    private func processes() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var key = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &key, 0, nil, &size) == noErr, size > 0 else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        var list = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(system, &key, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / stride))
    }

    private func value(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var key = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var result: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(object, &key, 0, nil, &size, &result) == noErr else { return nil }
        return result
    }
}
