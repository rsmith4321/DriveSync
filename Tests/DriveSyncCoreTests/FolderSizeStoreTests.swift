import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

extension EngineTests {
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
        #expect(snapshot.rows[pair.id]?["2024"] == FolderSizes(localBytes: 5, driveBytes: 11))
        #expect(snapshot.rows[pair.id]?["2025"] == nil)
        let reopened = FolderSizeStore()
        reopened.configure([profile], connections: [])
        #expect(reopened.inventories[profile.id] == snapshot)
        var revised = profile
        revised.pairs[0].includeSubfolders.append("2025")
        reopened.configure([revised], connections: [])
        #expect(reopened.inventories[profile.id] == nil)
        reopened.refresh(revised)
        reopened.cancel(revised.id)
        #expect(reopened.inventories[profile.id]?.isRefreshing == false)
        reopened.configure([], connections: [])
        #expect(reopened.inventories[profile.id] == nil)
    }
}
