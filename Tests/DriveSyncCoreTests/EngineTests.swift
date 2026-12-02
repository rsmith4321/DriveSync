import Foundation
import Testing
@testable import DriveSyncCore

/// These tests run the real bundled rclone against a local folder that stands in for Drive.
@Suite(.serialized)
struct EngineTests {
    private final class TemporaryDirectory {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-tests-\(UUID().uuidString)")
        deinit { try? FileManager.default.removeItem(at: url) }
    }
    private let temporary: TemporaryDirectory
    let root: URL
    let source: URL
    let drive: URL

    init() throws {
        useBundledTestEngine()
        temporary = TemporaryDirectory()
        root = temporary.url
        source = root.appendingPathComponent("Photos")
        drive = root.appendingPathComponent("Drive")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: drive.appendingPathComponent("Archive/Photos"), withIntermediateDirectories: true)
        setenv("DRIVESYNC_HOME", root.appendingPathComponent("state").path, 1)
        setenv("DRIVESYNC_TEST_REMOTE_TESTDRIVE", drive.path, 1)
    }

    func write(_ text: String, _ path: String, in base: URL) throws {
        let url = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func makePair(_ subfolders: [String] = []) throws -> (Profile, FolderPair) {
        var pair = FolderPair(name: "Photos", source: source.path, remote: "testdrive", destination: "Archive/Photos",
                              includeSubfolders: subfolders)
        pair.sourceIdentity = try SourceCheck.identify(pair.source)
        var schedule = Schedule()
        schedule.pauseOnBattery = false
        schedule.pauseWhenBusy = false
        schedule.preventSleep = false
        let profile = Profile(name: "Test", pairs: [pair], schedule: schedule, notify: false)
        return (profile, pair)
    }

    func contentsOfVersions(_ path: String, destination: String = "Archive/Photos") throws -> [String] {
        let versions = drive.appendingPathComponent(PairRules.versionRoot(for: destination))
        guard FileManager.default.fileExists(atPath: versions.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)
            .map { $0.appendingPathComponent(path) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .sorted()
    }

    func seed() throws {
        let remote = drive.appendingPathComponent("Archive/Photos")
        try write("new", "2020/new.jpg", in: source)
        try write("same", "2020/same.jpg", in: source)
        try write("same", "2020/same.jpg", in: remote)
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        for base in [source, remote] {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: base.appendingPathComponent("2020/same.jpg").path)
        }
        try write("changed locally", "2021/edit.jpg", in: source)
        try write("old", "2021/edit.jpg", in: remote)
        try FileManager.default.setAttributes([.modificationDate: date.addingTimeInterval(60)],
                                              ofItemAtPath: source.appendingPathComponent("2021/edit.jpg").path)
        try FileManager.default.setAttributes([.modificationDate: date],
                                              ofItemAtPath: remote.appendingPathComponent("2021/edit.jpg").path)
        try write("gone", "2019/deleted.jpg", in: remote)
        try write("junk", "2020/.DS_Store", in: source)
    }

    @Test func compareSortsFilesIntoNewChangedSameAndOnlyOnDrive() throws {
        try seed()
        let (profile, pair) = try makePair()
        let result = try Engine.compare(pair, profile: profile)
        #expect(result.tallies.new.files == 1)
        #expect(result.tallies.new.bytes == 3)
        #expect(result.tallies.changed.files == 1)
        #expect(result.tallies.same.files == 1)
        #expect(result.tallies.onlyOnDrive.files == 1)
        #expect(result.removals == ["2019/deleted.jpg"])
        #expect(result.mirrorReady)
        let year2020 = try #require(result.root.children?.first { $0.name == "2020" })
        #expect(year2020.tallies.new.files == 1 && year2020.tallies.same.files == 1)
        #expect(year2020.children?.contains { $0.name == ".DS_Store" } == false)
    }

    @Test func updateUploadsAndKeepsReplacedCopyWithoutDeleting() throws {
        try seed()
        let (profile, pair) = try makePair()
        let outcome = try Engine.run(pair, profile: profile, mode: .update, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.uploadedFiles == 2)
        let remote = drive.appendingPathComponent("Archive/Photos")
        #expect(try String(contentsOf: remote.appendingPathComponent("2021/edit.jpg"), encoding: .utf8) == "changed locally")
        #expect(FileManager.default.fileExists(atPath: remote.appendingPathComponent("2020/new.jpg").path))
        #expect(FileManager.default.fileExists(atPath: remote.appendingPathComponent("2019/deleted.jpg").path))
        #expect(!FileManager.default.fileExists(atPath: remote.appendingPathComponent("2020/.DS_Store").path))
        #expect(try contentsOfVersions("2021/edit.jpg") == ["old"])
    }

    @Test func everyFolderIsRecreatedOnDriveIncludingEmptyOnes() throws {
        try seed()
        try FileManager.default.createDirectory(at: source.appendingPathComponent("2025/Empty Shoot"), withIntermediateDirectories: true)
        let (profile, pair) = try makePair()
        let outcome = try Engine.run(pair, profile: profile, mode: .update, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        var isDir: ObjCBool = false
        let empty = drive.appendingPathComponent("Archive/Photos/2025/Empty Shoot").path
        #expect(FileManager.default.fileExists(atPath: empty, isDirectory: &isDir) && isDir.boolValue)
    }

    @Test func mirrorRemovesOnlyTheReviewedFilesIntoReplaced() throws {
        try seed()
        let (profile, pair) = try makePair()
        let preview = try Engine.compare(pair, profile: profile)
        // A new Drive-only file appears after the review: the approval no longer matches.
        try write("surprise", "2018/late.jpg", in: drive.appendingPathComponent("Archive/Photos"))
        #expect(throws: DriveSyncError.self) {
            try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: preview.removalDigest, deadline: nil,
                           control: { .run }, progress: { _ in })
        }
        let again = try Engine.compare(pair, profile: profile)
        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: again.removalDigest, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.removedFiles == 2)
        let remote = drive.appendingPathComponent("Archive/Photos")
        #expect(!FileManager.default.fileExists(atPath: remote.appendingPathComponent("2019/deleted.jpg").path))
        #expect(try contentsOfVersions("2019/deleted.jpg") == ["gone"])
    }

    @Test func mirrorModeRunsUnattendedAndMovesRemovalsToReplaced() throws {
        try seed()
        var (profile, pair) = try makePair()
        pair.mode = .mirror
        profile.pairs = [pair]
        let outcome = try Engine.run(pair, profile: profile, mode: pair.mode, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.removedFiles == 1)
        let remote = drive.appendingPathComponent("Archive/Photos")
        #expect(!FileManager.default.fileExists(atPath: remote.appendingPathComponent("2019/deleted.jpg").path))
        #expect(FileManager.default.fileExists(atPath: remote.appendingPathComponent("2020/new.jpg").path))
        #expect(try contentsOfVersions("2019/deleted.jpg") == ["gone"])
    }

    @Test func unattendedMirrorHoldsBackRemovalsWhenTheSourceLooksEmpty() throws {
        try write("a", "2019/a.jpg", in: drive.appendingPathComponent("Archive/Photos"))
        var (profile, pair) = try makePair()
        pair.mode = .mirror
        profile.pairs = [pair]
        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .failed)
        #expect(outcome.removedFiles == 0)
        #expect(outcome.message?.contains("nothing was removed") == true)
        #expect(FileManager.default.fileExists(atPath: drive.appendingPathComponent("Archive/Photos/2019/a.jpg").path))
    }

    @Test func pairsSavedBeforeModesExistedLoadAsUpdate() throws {
        let json = #"{"id":"\#(UUID().uuidString)","name":"","source":"/x","remote":"r","destination":"d","includeSubfolders":[],"filters":[]}"#
        let pair = try JSONDecoder().decode(FolderPair.self, from: Data(json.utf8))
        #expect(pair.mode == .update)
    }

    @Test func mirrorIsBlockedWhenTheLocalFolderLooksEmpty() throws {
        try write("a", "2019/a.jpg", in: drive.appendingPathComponent("Archive/Photos"))
        let (profile, pair) = try makePair()
        let result = try Engine.compare(pair, profile: profile)
        #expect(!result.mirrorReady)
    }

    @Test func subfolderPicksLimitTheCopy() throws {
        try seed()
        let (profile, pair) = try makePair(["2021"])
        let result = try Engine.compare(pair, profile: profile)
        #expect(result.tallies.new.files == 0)
        #expect(result.tallies.changed.files == 1)
        #expect(result.tallies.onlyOnDrive.files == 0)
    }

    @Test func replacedFolderIsRejectedAfterTheDriveChanges() throws {
        let (profile, pair) = try makePair()
        try FileManager.default.moveItem(at: source, to: root.appendingPathComponent("Original Photos"))
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        #expect(throws: DriveSyncError.self) { try Engine.compare(pair, profile: profile) }
    }

    @Test func commandLineRunWritesAReport() throws {
        try seed()
        let (profile, _) = try makePair()
        let report = try RunStore.runNow(profile)
        #expect(report.state == .complete)
        #expect(report.headline == "All backups complete")
        #expect(report.uploadedFiles == 2)
        #expect(RunStore.history().first?.id == report.id)
        #expect(RunStore.status()?.id == report.id)
    }
}

struct RuleTests {
    @Test func backupFolderSitsNextToTheDestination() {
        let date = ISO8601DateFormatter().date(from: "2026-12-01T12:00:00Z")!
        #expect(PairRules.backupPath(for: "Photo Archive/All Pictures", date: date).hasPrefix("Photo Archive/_Replaced/2026-12-0"))
        #expect(PairRules.backupPath(for: "Photo Archive/All Pictures", date: date).hasSuffix("/All Pictures"))
        #expect(PairRules.backupPath(for: "Backups", date: date).hasPrefix("_Replaced/"))
    }

    @Test func drivePathsRejectTheReservedFolderAndTricks() {
        #expect(PairRules.isSafeDrivePath("Photo Archive/All Pictures"))
        #expect(!PairRules.isSafeDrivePath(""))
        #expect(!PairRules.isSafeDrivePath("A/_replaced/B"))
        #expect(!PairRules.isSafeDrivePath("A/../B"))
        #expect(!PairRules.isSafeDrivePath("other:path"))
    }

    @Test func subfolderPicksBecomeEscapedIncludeRules() {
        let pair = FolderPair(source: "/x", remote: "d", destination: "y", includeSubfolders: ["2007", "Trip [1]"])
        let rules = Engine.filterRules(for: pair)
        #expect(rules.suffix(3) == ["+ /2007/**", "+ /Trip \\[1\\]/**", "- *"])
    }

    @Test func logReaderSpotsGoogleLimitsAndExplainsErrors() {
        var log = LogReader()
        log.observe(["level": "error", "msg": "Failed to copy: googleapi: Error 403: User rate limit exceeded., userRateLimitExceeded"])
        #expect(log.endedRateLimited)
        #expect(log.progress.googleDriveLimit?.kind == .requestRate)
        var other = LogReader()
        other.observe(["level": "error", "msg": "oauth2: cannot fetch token: invalid_grant", "object": "a.jpg"])
        #expect(other.diagnostic?.contains("Reconnect") == true)
        other.observe(["level": "info", "msg": "Copied (new)", "object": "b.jpg", "size": 10])
        #expect(other.copiedFiles == 1 && other.copiedBytes == 10)
    }

    @Test func nightlyDueDateIsTodayAfterTheTimeAndYesterdayBefore() {
        var schedule = Schedule()
        schedule.hour = 3
        let calendar = Calendar.current
        let morning = calendar.date(bySettingHour: 2, minute: 0, second: 0, of: Date())!
        let later = calendar.date(bySettingHour: 4, minute: 0, second: 0, of: Date())!
        #expect(calendar.isDate(RunStore.lastDueDate(schedule, now: later), inSameDayAs: later))
        #expect(!calendar.isDate(RunStore.lastDueDate(schedule, now: morning), inSameDayAs: morning))
    }
}

/// Starts a real background worker process (the built DriveSync binary) and waits for its report.
extension EngineTests {
    @Test func backgroundRunFinishesAfterTheStarterLetsGo() throws {
        let binary = try builtDriveSyncExecutable()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-worker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Photos"), drive = root.appendingPathComponent("Drive")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("2024"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        for i in 0..<20 { try Data(repeating: UInt8(i), count: 50_000).write(to: source.appendingPathComponent("2024/\(i).jpg")) }
        setenv("DRIVESYNC_HOME", root.appendingPathComponent("state").path, 1)
        setenv("DRIVESYNC_EXECUTABLE", binary.path, 1)
        setenv("DRIVESYNC_TEST_REMOTE_WORKERDRIVE", drive.path, 1)
        defer { unsetenv("DRIVESYNC_EXECUTABLE"); unsetenv("DRIVESYNC_TEST_REMOTE_WORKERDRIVE") }

        var pair = FolderPair(source: source.path, remote: "workerdrive", destination: "Backup/Photos")
        pair.sourceIdentity = try SourceCheck.identify(source.path)
        let profile = Profile(name: "Worker", pairs: [pair])
        try RunStore.start(profile)
        let deadline = Date().addingTimeInterval(30)
        var report = RunStore.status()
        while Date() < deadline, report?.state.isActive != false {
            Thread.sleep(forTimeInterval: 0.2)
            report = RunStore.status()
        }
        #expect(report?.state == .complete)
        #expect(report?.uploadedFiles == 20)
        #expect(FileManager.default.fileExists(atPath: drive.appendingPathComponent("Backup/Photos/2024/19.jpg").path))
        #expect(RunStore.history().count == 1)
    }
}
