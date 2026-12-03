import Foundation

/// Nightly runs use one launchd agent per backup, so they work with the app closed.
public enum Scheduler {
    public static let bundleID = Brand.bundleID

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
        guard profile.schedule.enabled else {
            try remove(profile.id)
            RunStore.handOffWaitingRetry(profile.id)
            return
        }
        let allowAnyPath = ProcessInfo.processInfo.environment["DRIVESYNC_ALLOW_ANY_PATH"] == "1"
        guard Paths.isInstalledApp || allowAnyPath else {
            throw fail("Move ShootCal Backup to your Applications folder before turning on nightly backups.")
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
        let service = "\(domain)/\(label(profile.id))"
        let cursor = try RunStore.cursorURL(profile.id)
        let previous = try? Data(contentsOf: url)
        let previousCursor = try? Data(contentsOf: cursor)
        let wasLoaded = previous != nil && launchctl(["print", service]) == 0
        if previous == data && wasLoaded { return }

        if wasLoaded {
            guard launchctl(["bootout", service]) == 0 else {
                throw fail("macOS couldn't unload the current nightly backup. Try changing it again.")
            }
        }
        do {
            try data.write(to: url, options: .atomic)
            if previous != data || previousCursor == nil {
                // A new schedule starts at its next occurrence.
                try JSON.write(RunStore.lastDueDate(profile.schedule, now: Date()), to: cursor)
            }
            guard launchctl(["bootstrap", domain, url.path]) == 0 else {
                throw fail("macOS didn't allow the nightly backup. Check System Settings → General → Login Items & Extensions, and allow ShootCal Backup.")
            }
        } catch {
            if let previous {
                try? previous.write(to: url, options: .atomic)
                if wasLoaded { launchctl(["bootstrap", domain, url.path]) }
            } else {
                JSON.remove(url)
            }
            if let previousCursor {
                try? previousCursor.write(to: cursor, options: .atomic)
            } else {
                JSON.remove(cursor)
            }
            throw error
        }
    }

    static func remove(_ id: UUID) throws {
        let url = plistURL(id)
        if FileManager.default.fileExists(atPath: url.path) {
            let service = "\(domain)/\(label(id))"
            if launchctl(["print", service]) == 0, launchctl(["bootout", service]) != 0 {
                throw fail("macOS couldn't unload the nightly backup. Try disabling it again.")
            }
            try FileManager.default.removeItem(at: url)
        }
        JSON.remove(try RunStore.cursorURL(id))
    }

    // MARK: Command-line tool

    public static var cliCandidates: [URL] {
        [URL(fileURLWithPath: "/usr/local/bin/\(Brand.command)"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(Brand.command)")]
    }

    public static var installedCLI: URL? {
        cliCandidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Installs a small `shootcal-backup` script that calls this app, for use from other scripts.
    @discardableResult
    public static func installCLI() throws -> URL {
        let header = "#!/bin/sh\n# Installed by ShootCal Backup. Runs ShootCal Backup's command-line mode.\n"
        let path = Paths.executable.path.replacingOccurrences(of: "'", with: "'\\''")
        let script = header + "exec '\(path)' \"$@\"\n"
        for url in cliCandidates {
            let dir = url.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                guard url.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path) else { continue }
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            guard FileManager.default.isWritableFile(atPath: dir.path) else { continue }
            if FileManager.default.fileExists(atPath: url.path) {
                guard let previous = try? String(contentsOf: url, encoding: .utf8), previous.hasPrefix(header),
                      (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { continue }
            }
            do {
                try Data(script.utf8).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                return url
            } catch { continue }
        }
        throw fail("ShootCal Backup couldn't install the command-line tool.")
    }
}
