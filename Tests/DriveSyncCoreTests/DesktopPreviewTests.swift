import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

extension EngineTests {
    @MainActor
    @Test func desktopPreviewFreshnessThroughZeroRemovalMirror() throws {
        // Leave the queued job available so this test can inspect its approval before the engine runs.
        setenv("DRIVESYNC_EXECUTABLE", "/usr/bin/true", 1)
        defer {
            unsetenv("DRIVESYNC_EXECUTABLE")
            try? FileManager.default.removeItem(at: root)
        }
        try write("upload", "file.txt", in: source)
        var (profile, pair) = try makePair()
        pair.mode = .mirror
        profile.pairs = [pair]
        let profileURL = try ProfileStore.url(profile.id)
        try JSON.write(profile, to: profileURL)
        let model = AppModel()
        let stale = try Engine.compare(pair, profile: profile)
        #expect(stale.removals.isEmpty)
        model.compares[pair.id] = .done(stale)

        profile.pairs[0].compareByChecksum = true
        try JSON.write(profile, to: profileURL)
        model.startReviewedMirror(profile, pair: pair, result: stale)
        #expect(model.compares[pair.id] == nil)
        #expect(model.alert?.contains("preview changed") == true)
        #expect(RunStore.status() == nil)

        pair = profile.pairs[0]
        let fresh = try Engine.compare(pair, profile: profile)
        model.compares[pair.id] = .done(fresh)
        let destination = drive.appendingPathComponent(pair.destination)
        try write("unreviewed", "unreviewed.txt", in: destination)
        model.startReviewedMirror(profile, pair: pair, result: fresh)
        let report = try #require(RunStore.status())
        let persistedJob = try JSON.read(Job.self, at: RunStore.jobURL(report.id))
        let job = try #require(persistedJob)
        #expect(job.mode == .mirror)
        #expect(job.approvals[pair.id.uuidString] == fresh.removalDigest)
        #expect(model.compares[pair.id] == nil)
        #expect(throws: (any Error).self) {
            try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: job.approvals[pair.id.uuidString],
                           deadline: nil, control: { .run }, progress: { _ in })
        }
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("unreviewed.txt").path))
    }
}
