import Foundation
import Testing
@testable import DriveSyncCore

struct RecoveryTests {
    @Test func browsesPerRunAndLegacyVersionsAndRestoresWithoutOverwriting() async throws {
        useBundledTestEngine()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let remote = "recovery" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let key = "DRIVESYNC_TEST_REMOTE_" + remote.uppercased()
        setenv(key, root.path, 1)
        defer { unsetenv(key) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pair = FolderPair(source: root.path, remote: remote, destination: "Backups/Photos")
        #expect(try await Versions.snapshots(for: pair).isEmpty)
        let today = PairRules.versionBackupPath(for: pair.destination)
        let next = PairRules.versionBackupPath(for: pair.destination)
        let legacy = "Backups/_Replaced/2026-01-01/Photos"
        for archive in [today, next, legacy, "Backups/_Replaced/2026-01-02/Unrelated"] {
            let dir = root.appendingPathComponent(archive).appendingPathComponent("Shoot [2]")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(archive.utf8).write(to: dir.appendingPathComponent("RAW #1.jpg"))
        }
        let versions = try await Versions.snapshots(for: pair)
        #expect(Set(versions.map(\.path)) == Set([today, next, legacy]))
        #expect(versions.filter(\.isDailyArchive).count == 1)
        let snapshot = try #require(versions.first { $0.path == today })
        let folders = try await Versions.items(in: snapshot, pair: pair, folders: [])
        #expect(folders.count == 1 && folders[0].isDirectory)
        let file = try #require(try await Versions.items(in: snapshot, pair: pair, folders: ["Shoot [2]"]).first)
        let out = root.appendingPathComponent("Recovered.jpg")
        try await Versions.restore(file, from: snapshot, pair: pair, folders: ["Shoot [2]"], to: out)
        #expect(try Data(contentsOf: out) == Data(today.utf8))
        try Data("keep this file".utf8).write(to: out)
        await #expect(throws: DriveSyncError.self) {
            try await Versions.restore(file, from: snapshot, pair: pair, folders: ["Shoot [2]"], to: out)
        }
        #expect(try Data(contentsOf: out) == Data("keep this file".utf8))
        // An archived path can be edited directly in Drive. Refuse different bytes even at the same length.
        let archived = root.appendingPathComponent(today + "/Shoot [2]/RAW #1.jpg")
        try Data(repeating: 0x41, count: today.utf8.count).write(to: archived)
        let changed = root.appendingPathComponent("Changed.jpg")
        await #expect(throws: DriveSyncError.self) {
            try await Versions.restore(file, from: snapshot, pair: pair, folders: ["Shoot [2]"], to: changed)
        }
        #expect(!FileManager.default.fileExists(atPath: changed.path))
        await #expect(throws: DriveSyncError.self) { try await Versions.items(in: snapshot, pair: pair, folders: [".."]) }
    }
}

extension EngineTests {
    @Test func overlappingProfilesFailAtSaveAndBeforeAnOldMirrorRuns() throws {
        var (first, pair) = try makePair()
        first.name = "First"
        try ProfileStore.save(first)
        try write("unrelated Drive photo", "only-on-drive.jpg", in: drive.appendingPathComponent("Archive/Photos"))
        pair.mode = .mirror
        pair.id = UUID()
        pair.destination = "Archive"
        let second = Profile(name: "Second", pairs: [pair], notify: false)
        #expect(throws: DriveSyncError.self) { try ProfileStore.save(second) }
        // The earlier release accepted this configuration. Persist it as a migration fixture.
        try JSON.write(second, to: ProfileStore.url(second.id))
        let report = try RunStore.runNow(second)
        #expect(report.state == .failed && report.message?.contains("overlaps") == true)
        #expect(FileManager.default.fileExists(atPath: drive.appendingPathComponent("Archive/Photos/only-on-drive.jpg").path))
    }
}
