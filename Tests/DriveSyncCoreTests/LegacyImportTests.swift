import Foundation
import Testing
@testable import DriveSyncCore

extension EngineTests {
    @Test func importCopiesADriveSyncSetupAndLeavesNightlyRunsWithDriveSync() throws {
        #expect(Paths.legacyHome.lastPathComponent == "DriveSync")
        #expect(Brand.legacyName == "DriveSync")
        let legacy = root.appendingPathComponent("legacy")
        setenv("DRIVESYNC_LEGACY_HOME", legacy.path, 1)
        defer { unsetenv("DRIVESYNC_LEGACY_HOME") }
        var (profile, _) = try makePair()
        profile.schedule.enabled = true
        let profiles = legacy.appendingPathComponent("profiles")
        try FileManager.default.createDirectory(at: profiles, withIntermediateDirectories: true)
        try JSON.write(profile, to: profiles.appendingPathComponent("\(profile.id.uuidString).json"))
        let history = legacy.appendingPathComponent("history")
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: history.appendingPathComponent("old.json"))
        let runtime = legacy.appendingPathComponent("runtime")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: runtime.appendingPathComponent("status.json"))

        #expect(LegacyImport.isAvailable)
        let summary = try LegacyImport.run()
        #expect(summary.backups == 1)
        #expect(summary.schedulesLeftOff == 1)

        let imported = try ProfileStore.all()
        #expect(imported.map(\.id) == [profile.id])
        #expect(imported.first?.schedule.enabled == false)
        #expect(FileManager.default.fileExists(atPath: Paths.home.appendingPathComponent("history/old.json").path))
        #expect(!FileManager.default.fileExists(atPath: Paths.home.appendingPathComponent("runtime/status.json").path))
        // DriveSync's own copy is unchanged, and a second import is refused.
        let original = try JSON.read(Profile.self, at: profiles.appendingPathComponent("\(profile.id.uuidString).json"))
        #expect(original?.schedule.enabled == true)
        #expect(!LegacyImport.isAvailable)
    }
}
