import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import UserNotifications

enum Power {
    static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == kIOPMBatteryPowerKey
    }

    /// The Mac is hot or in Low Power Mode, so a long upload should wait.
    static var busy: Bool {
        let info = ProcessInfo.processInfo
        return info.thermalState == .serious || info.thermalState == .critical || info.isLowPowerModeEnabled
    }
}

/// Keeps the Mac from idle-sleeping while a backup runs.
final class SleepAssertion {
    private var id: IOPMAssertionID = 0
    private var active = false

    init(_ enabled: Bool) {
        guard enabled else { return }
        active = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                             IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                             "DriveSync is backing up to Google Drive" as CFString, &id) == kIOReturnSuccess
    }

    deinit {
        if active { IOPMAssertionRelease(id) }
    }
}

enum Notifier {
    static func post(title: String, body: String) {
        // Only an app bundle can post notifications (not `swift run` builds).
        guard Bundle.main.bundleIdentifier != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        let done = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().add(request) { _ in done.signal() }
        _ = done.wait(timeout: .now() + 5)
    }
}

enum Spawn {
    /// Starts this executable in its own session so it keeps running after the app quits.
    static func detached(_ arguments: [String]) throws {
        let path = Paths.executable.path
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd in 0...2 {
            posix_spawn_file_actions_addopen(&actions, Int32(fd), "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        let argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, path, &actions, &attr, argv, environ)
        guard status == 0 else { throw fail("DriveSync couldn't start the background upload (error \(status)).") }
        DispatchQueue.global().async { var s: Int32 = 0; waitpid(pid, &s, 0) }
    }
}

public enum Format {
    public static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    public static func speed(_ bytesPerSecond: Double) -> String {
        bytes(Int64(bytesPerSecond)) + "/s"
    }

    public static func duration(_ seconds: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = seconds >= 86_400 ? [.day, .hour] : seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        return f.string(from: max(0, seconds)) ?? ""
    }

    public static func count(_ value: Int64) -> String { value.formatted() }

    /// Days of uploading left, given Google's 750 GB daily limit and the current speed.
    public static func daysLeft(remainingBytes: Int64, speed: Double) -> Double? {
        guard remainingBytes > 0 else { return 0 }
        let perDay = min(Double(googleDailyUploadLimit), speed > 0 ? speed * 86_400 : Double(googleDailyUploadLimit))
        return Double(remainingBytes) / perDay
    }
}
