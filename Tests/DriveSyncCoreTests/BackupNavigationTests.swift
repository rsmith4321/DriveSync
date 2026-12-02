import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

extension EngineTests {
    @MainActor
    @Test func goingBackKeepsCompletedAndRunningComparisonResults() throws {
        try write("new photo", "photo.txt", in: source)
        let (profile, pair) = try makePair()
        try JSON.write(profile, to: ProfileStore.url(profile.id))
        let model = AppModel()
        #expect(model.selection == .backups)

        let cached = try Engine.compare(pair, profile: profile)
        model.compares[pair.id] = .done(cached)
        model.openProfile(profile.id)
        #expect(model.selection == .profile(profile.id))
        #expect(model.comparisonPair(for: profile) == nil)

        model.openComparison(profile, pairID: pair.id)
        #expect(model.comparisonPair(for: profile)?.id == pair.id)
        model.openProfile(profile.id)
        #expect(model.comparisonPair(for: profile) == nil)
        model.openBackups()
        #expect(model.selection == .backups)
        model.openComparison(profile, pairID: pair.id)
        guard case .done(let reopened) = model.compares[pair.id] else {
            Issue.record("Opening a cached result started another comparison.")
            return
        }
        #expect(reopened.date == cached.date)
        #expect(reopened.tallies.upload.bytes == cached.tallies.upload.bytes)

        var inProgress = TransferProgress()
        inProgress.listed = 42
        model.compares[pair.id] = .running(inProgress)
        model.selection = .reports
        #expect(model.comparisonPair(for: profile) == nil)
        model.openComparison(profile, pairID: pair.id)
        guard case .running(let reopenedProgress) = model.compares[pair.id] else {
            Issue.record("Leaving Compare discarded a running comparison.")
            return
        }
        #expect(reopenedProgress.listed == 42)
        model.cancelCompare(pair.id)
        #expect(model.compares[pair.id] == nil)
    }

    @MainActor
    @Test func openingBackupComparisonStartsOnlyMissingPairs() async throws {
        try write("new photo", "photo.txt", in: source)
        var (profile, first) = try makePair()
        var second = first
        second.id = UUID()
        second.name = "Other Pictures"
        second.destination = "Archive/Other Pictures"
        profile.pairs.append(second)
        let unrelated = Profile(name: "Other Backup")
        try JSON.write(profile, to: ProfileStore.url(profile.id))
        try JSON.write(unrelated, to: ProfileStore.url(unrelated.id))

        let model = AppModel()
        let cached = try Engine.compare(first, profile: profile)
        model.compares[first.id] = .done(cached)
        model.openComparison(profile, pairID: second.id, compareAll: true)
        #expect(model.comparisonPair(for: profile)?.id == second.id)
        #expect(model.comparisonPair(for: unrelated) == nil)
        #expect(model.isComparing(profile))

        model.openBackups()
        #expect(model.selection == .backups)
        let deadline = Date().addingTimeInterval(8)
        while model.isComparing(profile), Date() < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        guard case .done(let firstResult) = model.compares[first.id],
              case .done(let secondResult) = model.compares[second.id] else {
            model.cancelCompare(second.id)
            Issue.record("Expected the cached and continued folder previews.")
            return
        }
        #expect(firstResult.date == cached.date)
        #expect(secondResult.tallies.upload.files == 1)
        #expect(model.selection == .backups)
    }
}
