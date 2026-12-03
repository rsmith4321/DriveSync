import Foundation
import Security

/// Brings an existing setup over from the app's earlier name (DriveSync): backups, folder pairs,
/// Google Drive connections, history, size measurements and upload counts. The DriveSync copy is
/// left exactly as it was.
public enum LegacyImport {
    public struct Summary: Equatable, Sendable {
        public var backups: Int
        public var connections: Int
        /// Backups that ran nightly in DriveSync. Their schedule starts off here so the two apps
        /// never back up the same folders at the same time.
        public var schedulesLeftOff: Int
    }

    /// Folders copied as they are. Run state, logs and retries belong to the old app.
    static let folders = ["profiles", "settings", "history", "pending", "folder-sizes"]
    static let legacyKeychainService = "DriveSync Google Drive connection"

    static var source: URL {
        if let custom = ProcessInfo.processInfo.environment["DRIVESYNC_LEGACY_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return Paths.legacyHome
    }

    /// True when DriveSync has backups and this app has none yet.
    public static var isAvailable: Bool {
        guard source.standardizedFileURL != Paths.home.standardizedFileURL else { return false }
        return !jsonFiles(in: source.appendingPathComponent("profiles")).isEmpty
            && ((try? ProfileStore.all()) ?? []).isEmpty
    }

    /// A DriveSync backup process that is still running (it would keep changing the files).
    public static var legacyIsRunning: Bool {
        // Tests point at a stand-in DriveSync folder; the Mac's real DriveSync doesn't matter there.
        if ProcessInfo.processInfo.environment["DRIVESYNC_LEGACY_HOME"]?.isEmpty == false { return false }
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axo", "command="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return false }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()
        return output.split(separator: "\n").contains { line in
            line.contains("/\(Brand.legacyName).app/Contents/MacOS/\(Brand.legacyName) __")
        }
    }

    public static func run() throws -> Summary {
        guard isAvailable else { throw fail("There is no DriveSync setup to import, or this app already has backups.") }
        guard !legacyIsRunning else {
            throw fail("DriveSync is still backing up. Stop the backup in DriveSync and quit it, then import again.")
        }
        let fm = FileManager.default
        for folder in folders {
            let from = source.appendingPathComponent(folder, isDirectory: true)
            guard fm.fileExists(atPath: from.path) else { continue }
            let to = try Paths.directory(folder)
            for item in try fm.contentsOfDirectory(at: from, includingPropertiesForKeys: nil) {
                let target = to.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: target.path) { continue }
                try fm.copyItem(at: item, to: target)
            }
        }

        // Nightly runs stay with DriveSync until it's turned off there.
        var schedulesLeftOff = 0
        let profiles = try Paths.directory("profiles")
        var backups = 0
        for url in jsonFiles(in: profiles) {
            guard var profile = try JSON.read(Profile.self, at: url) else { continue }
            backups += 1
            if profile.schedule.enabled {
                profile.schedule.enabled = false
                schedulesLeftOff += 1
                try JSON.write(profile, to: url)
            }
        }

        // Google sign-ins live in the Keychain under DriveSync's name. macOS may ask once to allow it.
        var connections = 0
        for name in ((try? Connections.all()) ?? []).map(\.name) {
            guard (try? Keychain.read(name)) == nil, let data = readLegacyKeychain(name) else { continue }
            try Keychain.write(name, data: data)
            connections += 1
        }
        return Summary(backups: backups, connections: connections, schedulesLeftOff: schedulesLeftOff)
    }

    static func readLegacyKeychain(_ account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyKeychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func jsonFiles(in directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
    }
}
