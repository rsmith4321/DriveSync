import Foundation
import Testing
@testable import DriveSyncCore

extension EngineTests {
    private var destinationFolder: URL { drive.appendingPathComponent("Archive/Photos") }

    private func setTime(_ seconds: TimeInterval, for relativePath: String, under folder: URL) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)],
            ofItemAtPath: folder.appendingPathComponent(relativePath).path
        )
    }

    @Test func mirrorRemovesFilesWithoutPruningTheirDriveFolders() throws {
        let (profile, pair) = try makePair()
        let gone = "obsolete/nested/gone.jpg"
        let excludedSibling = "excluded/.DS_Store"
        let lateSibling = "late/unreviewed.jpg"
        let reappeared = "returned/photo.jpg"
        let reviewed = [gone, "excluded/gone.jpg", "late/gone.jpg", reappeared]
        for path in reviewed {
            try write("previous Drive contents", path, in: destinationFolder)
        }
        try write("excluded sibling", excludedSibling, in: destinationFolder)
        try write("new upload", "new.jpg", in: source)
        let preview = try Engine.compare(pair, profile: profile, mode: .mirror)
        #expect(preview.removals == reviewed.sorted())

        let manager = FileManager.default
        var interveningWrites: Result<Void, any Error>?
        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: preview.removalDigest,
                                     deadline: nil, control: { .run }) { _ in
            if interveningWrites == nil && manager.fileExists(atPath: destinationFolder.appendingPathComponent("new.jpg").path) {
                interveningWrites = Result {
                    try write("unreviewed sibling", lateSibling, in: destinationFolder)
                    try write("photo returned to Mac before removal", reappeared, in: source)
                }
            }
        }
        try #require(interveningWrites).get()
        #expect(outcome.state == .complete)
        #expect(outcome.removedFiles == 3)
        #expect(manager.fileExists(atPath: destinationFolder.appendingPathComponent("obsolete/nested").path))
        #expect(!manager.fileExists(atPath: destinationFolder.appendingPathComponent(gone).path))
        // On Drive the removal goes to the Trash. Removed files are not kept as versions.
        #expect(try contentsOfVersions(gone).isEmpty)
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent(excludedSibling), encoding: .utf8) == "excluded sibling")
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent(lateSibling), encoding: .utf8) == "unreviewed sibling")
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent(reappeared), encoding: .utf8) == "photo returned to Mac before removal")
    }

    /// Mirror's removals go to Google Drive's Trash, even when a connection was imported with use_trash off.
    @Test func mirrorRemovalStageUsesDriveTrash() throws {
        let (profile, pair) = try makePair()
        let args = Engine.removalArguments(pair, profile: profile, list: "/tmp/list", count: 3)
        #expect(args.first == "sync")
        #expect(args.contains("--drive-use-trash=true"))
        #expect(!args.contains("--backup-dir"))
        #expect(args.contains("--files-from0"))
        let cap = try #require(args.firstIndex(of: "--max-delete"))
        #expect(args[args.index(after: cap)] == "3")
    }

    @Test func updatePreservesNewerDriveCopiesAndCompareShowsWhy() throws {
        let (profile, pair) = try makePair()
        for (path, remoteContents) in [("same-size.jpg", "new"), ("different-size.jpg", "newer file")] {
            try write("old", path, in: source)
            try write(remoteContents, path, in: destinationFolder)
            try setTime(1_600_000_000, for: path, under: source)
            try setTime(1_600_000_060, for: path, under: destinationFolder)
        }
        try write("local file", "new.jpg", in: source)
        try write("new", "new-local-same-size.jpg", in: source)
        try write("old", "new-local-same-size.jpg", in: destinationFolder)
        try setTime(1_600_000_060, for: "new-local-same-size.jpg", under: source)
        try setTime(1_600_000_000, for: "new-local-same-size.jpg", under: destinationFolder)

        let preview = try Engine.compare(pair, profile: profile)
        #expect(preview.tallies.newerOnDrive.files == 2)
        #expect(preview.tallies.upload.files == 2)
        #expect(try Engine.remaining(pair, profile: profile, control: { .run }) == preview.tallies.upload)

        let outcome = try Engine.run(pair, profile: profile, mode: .update, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.uploadedFiles == 2)
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent("same-size.jpg"), encoding: .utf8) == "new")
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent("different-size.jpg"), encoding: .utf8) == "newer file")
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent("new-local-same-size.jpg"), encoding: .utf8) == "new")
        #expect(try contentsOfVersions("different-size.jpg").isEmpty)
    }

    @Test func mirrorOnceMatchesLocalContentEvenWhenDriveIsNewer() throws {
        let (profile, pair) = try makePair()
        try write("local", "photo.jpg", in: source)
        try write("newer on Drive", "photo.jpg", in: destinationFolder)
        try write("remote only", "obsolete.jpg", in: destinationFolder)
        try setTime(1_600_000_000, for: "photo.jpg", under: source)
        try setTime(1_600_000_060, for: "photo.jpg", under: destinationFolder)

        let updatePreview = try Engine.compare(pair, profile: profile)
        let mirrorPreview = try Engine.compare(pair, profile: profile, mode: .mirror)
        #expect(updatePreview.removalDigest == mirrorPreview.removalDigest)
        #expect(updatePreview.tallies.newerOnDrive.files == 1)
        #expect(mirrorPreview.tallies.changed.files == 1)
        #expect(try Engine.remaining(pair, profile: profile, mode: .mirror, control: { .run }).files == 1)
        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: mirrorPreview.removalDigest,
                                     deadline: nil, control: { .run }, progress: { _ in })

        #expect(outcome.state == .complete)
        #expect(outcome.uploadedFiles == 1)
        #expect(outcome.removedFiles == 1)
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent("photo.jpg"), encoding: .utf8) == "local")
        #expect(try contentsOfVersions("photo.jpg") == ["newer on Drive"])
        #expect(try contentsOfVersions("obsolete.jpg").isEmpty)
    }

    @Test func checksumDetectsDifferentContentsWhenSizeAndTimeMatch() throws {
        let (profile, savedPair) = try makePair()
        var pair = savedPair
        try write("foo", "photo.jpg", in: source)
        try write("bar", "photo.jpg", in: destinationFolder)
        try setTime(1_600_000_000, for: "photo.jpg", under: source)
        try setTime(1_600_000_000, for: "photo.jpg", under: destinationFolder)
        #expect(try Engine.compare(pair, profile: profile).tallies.same.files == 1)

        pair.compareByChecksum = true
        #expect(try Engine.compare(pair, profile: profile).tallies.changed.files == 1)
        #expect(try Engine.remaining(pair, profile: profile, control: { .run }).files == 1)
        let outcome = try Engine.run(pair, profile: profile, mode: .update, approvedDigest: nil, deadline: nil,
                                     control: { .run }, progress: { _ in })
        #expect(outcome.uploadedFiles == 1)
        #expect(try String(contentsOf: destinationFolder.appendingPathComponent("photo.jpg"), encoding: .utf8) == "foo")
    }

    @Test func separateRunsRetainEveryArchivedVersionOfTheSamePath() throws {
        let (profile, pair) = try makePair()
        try write("version one", "photo.jpg", in: destinationFolder)
        try setTime(1_600_000_000, for: "photo.jpg", under: destinationFolder)
        for (contents, time) in [("version two", 1_600_000_060.0), ("version three", 1_600_000_120.0)] {
            try write(contents, "photo.jpg", in: source)
            try setTime(time, for: "photo.jpg", under: source)
            let outcome = try Engine.run(pair, profile: profile, mode: .update, approvedDigest: nil, deadline: nil,
                                         control: { .run }, progress: { _ in })
            #expect(outcome.state == .complete)
        }
        #expect(try contentsOfVersions("photo.jpg") == ["version one", "version two"])
    }

    @Test func customIncludesCannotBroadenSelectedFoldersInMirror() throws {
        let (profile, savedPair) = try makePair(["Trip", "Trip [2]", "旅行"])
        var pair = savedPair
        pair.mode = .mirror
        pair.filters = ["- filtered.jpg", "+ *.jpg"]
        for path in ["Trip/keep.txt", "Trip [2]/keep.jpg", "旅行/keep.jpg", "Outside/new.jpg", "Trip [2] copy/new.jpg", "root.jpg"] {
            try write("local", path, in: source)
        }
        for path in ["Trip/old.jpg", "Trip/filtered.jpg", "Outside/old.jpg", "Trip [2] copy/old.jpg", "root-old.jpg"] {
            try write("remote", path, in: destinationFolder)
        }
        let preview = try Engine.compare(pair, profile: profile)
        #expect(preview.removals == ["Trip/old.jpg"])
        #expect(preview.tallies.upload.files == 3)

        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: preview.removalDigest,
                                     deadline: nil, control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.uploadedFiles == 3)
        #expect(outcome.removedFiles == 1)
        let manager = FileManager.default
        for path in ["Trip/filtered.jpg", "Outside/old.jpg", "Trip [2] copy/old.jpg", "root-old.jpg"] {
            #expect(manager.fileExists(atPath: destinationFolder.appendingPathComponent(path).path))
        }
        for path in ["Trip/old.jpg", "Outside/new.jpg", "Trip [2] copy/new.jpg", "root.jpg"] {
            #expect(!manager.fileExists(atPath: destinationFolder.appendingPathComponent(path).path))
        }
    }

    @Test func previewSignalsOnlyEmptyFolderCreations() throws {
        let (profile, pair) = try makePair()
        try FileManager.default.createDirectory(at: source.appendingPathComponent("Empty Shoot"), withIntermediateDirectories: true)
        let result = try Engine.compare(pair, profile: profile)
        #expect(result.hasUpdates)
        #expect(result.pendingFolderCreations == 1)
        #expect(result.tallies.upload.files == 0)
    }

    @Test func recoveryStagingIsExcludedFromCompareAndSyncAtEveryDepth() throws {
        let (profile, pair) = try makePair()
        let rootStaging = ".drivesync-restore-root/download"
        let nestedStaging = "Shoot/.drivesync-restore-nested/download"
        for path in [rootStaging, nestedStaging] {
            try write("private temporary recovery bytes", path, in: source)
            try write("existing Drive file", path, in: destinationFolder)
        }
        try write("ready", "Shoot/restored.jpg", in: source)
        let result = try Engine.compare(pair, profile: profile, mode: .mirror)
        #expect(result.tallies.upload.files == 1)
        #expect(result.removals.isEmpty)

        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: result.removalDigest,
                                     deadline: nil, control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.uploadedFiles == 1)
        for path in [rootStaging, nestedStaging] {
            #expect(try String(contentsOf: destinationFolder.appendingPathComponent(path), encoding: .utf8) == "existing Drive file")
        }
    }

    @Test func zeroRemovalApprovalRejectsLateDriveFile() throws {
        let (profile, pair) = try makePair()
        try write("local", "photo.jpg", in: source)
        let preview = try Engine.compare(pair, profile: profile, mode: .mirror)
        #expect(preview.removals.isEmpty)
        try write("created after Compare", "late.jpg", in: destinationFolder)
        #expect(throws: DriveSyncError.self) {
            try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: preview.removalDigest,
                           deadline: nil, control: { .run }, progress: { _ in })
        }
        #expect(FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("late.jpg").path))
        #expect(!FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("photo.jpg").path))
    }

    @Test func deadlineOrCancellationDuringMirrorCompareSkipsWrites() throws {
        let (profile, pair) = try makePair()
        try write("local", "photo.jpg", in: source)
        try write("Drive", "obsolete.jpg", in: destinationFolder)
        let timedOut = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: nil,
                                      deadline: Date.distantPast, control: { .run }, progress: { _ in })
        #expect(timedOut.state == .timeLimit)
        let cancelled = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: nil,
                                      deadline: nil, control: { .cancel }, progress: { _ in })
        #expect(cancelled.state == .cancelled)
        #expect(FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("obsolete.jpg").path))
        #expect(!FileManager.default.fileExists(atPath: destinationFolder.appendingPathComponent("photo.jpg").path))
    }
}
