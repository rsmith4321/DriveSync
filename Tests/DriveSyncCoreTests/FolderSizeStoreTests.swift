import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

extension EngineTests {
    @MainActor
    @Test func localSelectionIsMeasuredOfflineAndSurvivesAnUnavailableDrive() async throws {
        var (profile, pair) = try makePair(["2024"])
        pair.remote = "disconnected"
        profile.pairs = [pair]
        try write("photo", "2024/shoot/photo.dng", in: source)
        try write("untouched", "2025/other.dng", in: source)
        let store = FolderSizeStore()
        store.configure([profile], connections: [])
        func finish() async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(15))
            while store.inventories[profile.id]?.isRefreshing == true, ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(store.inventories[profile.id]?.isRefreshing == false)
        }
        store.measureIfNeeded(profile)
        try await finish()
        #expect(store.inventories[profile.id]?.selectedLocalBytes == 5)
        #expect(store.inventories[profile.id]?.error == nil)
        #expect(store.inventories[profile.id]?.refreshedAt == nil)
        try write("larger photo", "2024/shoot/photo.dng", in: source)
        store.refresh(profile)
        try await finish()
        #expect(store.inventories[profile.id]?.error != nil)
        #expect(store.inventories[profile.id]?.selectedLocalBytes == 12)
        let reopened = FolderSizeStore()
        reopened.configure([profile], connections: [])
        #expect(reopened.inventories[profile.id]?.selectedLocalBytes == 12)
    }

    @Test func folderSelectionMathMatchesPickListsAndExclusions() {
        let rows: [String: FolderSizes] = [
            "": FolderSizes(localBytes: 100), "2024": FolderSizes(localBytes: 60), "2024/a": FolderSizes(localBytes: 25),
            "2024/a/x": FolderSizes(localBytes: 5), "2025": FolderSizes(localBytes: 30),
        ]
        var pair = FolderPair(source: "/tmp", remote: "r", destination: "d", includeSubfolders: ["2024"])
        #expect(FolderSelection.selected(pair, rows: rows) { $0.localBytes } == 60)
        #expect(FolderSelection.isIncluded("2024/a", in: pair))
        #expect(!FolderSelection.isIncluded("2025", in: pair))
        pair.excludedSubfolders = ["2024/a", "2024/a/x"]
        #expect(FolderSelection.selected(pair, rows: rows) { $0.localBytes } == 35)
        pair.includeSubfolders = []
        pair.excludedSubfolders = ["2025"]
        // Whole folder: root files (100 - 60 - 30 = 10) and folders added later are included.
        #expect(FolderSelection.selected(pair, rows: rows) { $0.localBytes } == 70)
        #expect(FolderSelection.isIncluded("2026", in: pair))
        #expect(FolderTreeView.hasEncodedName("空␊Empty"))
        #expect(!FolderTreeView.hasEncodedName("2024/01-10"))
    }

    @MainActor
    @Test func sizeRefreshIsOnDemandAndCacheBelongsToTheSavedScope() async throws {
        let (profile, pair) = try makePair(["2024"])
        try write("local", "2024/shoot/photo.dng", in: source)
        try write("remote file", "Archive/Photos/2024/shoot/photo.dng", in: drive)
        try write("excluded", "2025/extra.dng", in: source)
        let store = FolderSizeStore()
        store.configure([profile], connections: [])
        #expect(store.inventories[profile.id] == nil)
        store.refresh(profile)
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while store.inventories[profile.id]?.isRefreshing == true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let snapshot = try #require(store.inventories[profile.id])
        #expect(!snapshot.isRefreshing && snapshot.refreshedAt != nil)
        #expect(snapshot.rows[pair.id]?["2024"] == FolderSizes(localBytes: 5, driveBytes: 11, localFiles: 1, driveFiles: 1))
        #expect(snapshot.rows[pair.id]?["2024/shoot"]?.localBytes == 5)
        // Unticked folders are measured too, so ticking them needs no new scan.
        #expect(snapshot.rows[pair.id]?["2025"] == FolderSizes(localBytes: 8, localFiles: 1))
        #expect(snapshot.selectedLocalBytes == 5)
        let reopened = FolderSizeStore()
        reopened.configure([profile], connections: [])
        #expect(reopened.inventories[profile.id] == snapshot)
        var revised = profile
        revised.pairs[0].includeSubfolders = []
        revised.pairs[0].excludedSubfolders = ["2024/shoot"]
        reopened.configure([revised], connections: [])
        #expect(reopened.inventories[profile.id] == snapshot)
        let rows = try #require(snapshot.rows[pair.id])
        #expect(FolderSelection.selected(revised.pairs[0], rows: rows) { $0.localBytes } == 8)
        revised.pairs[0].destination = "Archive/Elsewhere"
        reopened.configure([revised], connections: [])
        #expect(reopened.inventories[profile.id] == nil)
        reopened.refresh(revised)
        reopened.cancel(revised.id)
        #expect(reopened.inventories[profile.id]?.isRefreshing == false)
        reopened.configure([], connections: [])
        #expect(reopened.inventories[profile.id] == nil)
    }
}
