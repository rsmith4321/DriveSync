import Foundation

/// Nightly runs use one launchd agent per backup, so they work with the app closed.
public enum Scheduler {
    public static let bundleID = "com.ryansmithphotography.drivesync"

    static func label(_ id: UUID) -> String { "\(bundleID).nightly.\(id.uuidString.lowercased())" }

    static func plistURL(_ id: UUID) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label(id)).plist")
    }

    static var domain: String { "gui/\(getuid())" }

    public static func isInstalled(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: plistURL(id).path)
    }

    @discardableResult
    static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static func apply(_ profile: Profile) throws {
        guard profile.schedule.enabled else { return try remove(profile.id) }
        let allowAnyPath = ProcessInfo.processInfo.environment["DRIVESYNC_ALLOW_ANY_PATH"] == "1"
        guard Paths.isInstalledApp || allowAnyPath else {
            throw fail("Move DriveSync to your Applications folder before turning on nightly backups.")
        }
        let url = plistURL(profile.id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": label(profile.id),
            "ProgramArguments": [Paths.executable.path, "__nightly", profile.id.uuidString],
            "StartCalendarInterval": ["Hour": profile.schedule.hour, "Minute": profile.schedule.minute],
            // Check again every 5 minutes: catches a night the Mac slept through, and Google-limit retries.
            "StartInterval": 300,
            "LimitLoadToSessionType": "Aqua",
            "AssociatedBundleIdentifiers": [bundleID],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        launchctl(["bootout", "\(domain)/\(label(profile.id))"])
        try data.write(to: url, options: .atomic)
        // Don't run tonight's schedule for a time that has already passed today.
        try JSON.write(RunStore.lastDueDate(profile.schedule, now: Date()), to: RunStore.cursorURL(profile.id))
        guard launchctl(["bootstrap", domain, url.path]) == 0 else {
            try? FileManager.default.removeItem(at: url)
            throw fail("macOS didn't allow the nightly backup. Check System Settings → General → Login Items & Extensions, and allow DriveSync.")
        }
    }

    static func remove(_ id: UUID) throws {
        launchctl(["bootout", "\(domain)/\(label(id))"])
        try? FileManager.default.removeItem(at: plistURL(id))
        JSON.remove(try RunStore.cursorURL(id))
    }

    // MARK: Command-line tool

    public static var cliCandidates: [URL] {
        [URL(fileURLWithPath: "/usr/local/bin/drivesync"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/drivesync")]
    }

    public static var installedCLI: URL? {
        cliCandidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Installs a small `drivesync` script that calls this app, for use from other scripts.
    @discardableResult
    public static func installCLI() throws -> URL {
        let script = "#!/bin/sh\n# Installed by DriveSync. Runs DriveSync's command-line mode.\nexec \"\(Paths.executable.path)\" \"$@\"\n"
        for url in cliCandidates {
            let dir = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                guard url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path) else { continue }
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            guard FileManager.default.isWritableFile(atPath: dir.path) else { continue }
            do {
                try Data(script.utf8).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                return url
            } catch { continue }
        }
        throw fail("DriveSync couldn't install the command-line tool.")
    }
}
