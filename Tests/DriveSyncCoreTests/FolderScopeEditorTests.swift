import Foundation
import Testing
@testable import DriveSync

struct FolderScopeEditorTests {
    @Test func newWholeFolderScopeIncludesFutureFoldersAndCanExcludeANestedBranch() {
        var scope = FolderScopeSelection(includes: [], excludes: [])
        #expect(scope.canSave)
        #expect(scope.isIncluded("Photos"))
        scope.setIncluded(false, path: "Photos/Unedited")
        #expect(scope.savedExcludes == ["Photos/Unedited"])
        #expect(scope.isIncluded("Photos"))
        #expect(scope.hasExcludedDescendants("Photos"))
        #expect(!scope.hasExcludedDescendants("Photo"))
        #expect(!scope.isIncluded("Photos/Unedited/Next Import"))
        #expect(scope.isIncluded("Photos/Unedited Archives"))
        #expect(scope.isIncluded("New Event"))
        scope.setIncluded(true, path: "Photos/Unedited")
        #expect(scope.savedExcludes.isEmpty)
    }

    @Test func removingParentExclusionKeepsASeparateNestedExclusion() {
        var scope = FolderScopeSelection(includes: [], excludes: ["Missing/Old", "Photos/Private"])
        scope.setIncluded(false, path: "Photos")
        #expect(scope.parentExcludes("Photos/Private"))
        scope.setIncluded(true, path: "Photos/Private")
        #expect(scope.savedExcludes.contains("Photos/Private"))
        scope.excludes.remove("Photos")
        scope.excludes.remove("Missing/Old")
        #expect(scope.isIncluded("Photos/Portfolio"))
        #expect(scope.savedExcludes == ["Photos/Private"])
    }

    @Test func selectedScopeKeepsSavedPicksUntilExplicitlySwitched() {
        var scope = FolderScopeSelection(includes: ["Missing", "Photos"], excludes: ["Missing", "Photos/Private"])
        #expect(scope.mode == .selected)
        #expect(!scope.broadensLegacyScope)
        #expect(!scope.isIncluded("Missing"))
        #expect(scope.savedIncludes == ["Missing", "Photos"])
        #expect(!scope.isIncluded("New Event"))
        scope.mode = .whole
        #expect(scope.savedIncludes.isEmpty)
        #expect(scope.broadensLegacyScope)
        #expect(scope.savedExcludes == ["Missing", "Photos/Private"])
        scope.mode = .selected
        #expect(scope.savedIncludes == ["Missing", "Photos"])
        scope.setIncluded(false, path: "Missing")
        scope.setIncluded(false, path: "Photos")
        #expect(!scope.canSave)
    }

    @Test func browserLoadsOneLevelAndSkipsFolderSymlinks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-picker-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let photos = root.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: photos.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("A File.txt"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: photos)
        let listing = LocalFolderListing()
        let top = try await listing.children(of: "", under: root)
        #expect(top.map(\.path) == ["Photos"])
        let nested = try await listing.children(of: "Photos", under: root)
        #expect(nested.map(\.path) == ["Photos/Nested"])
        await #expect(throws: (any Error).self) { try await listing.children(of: "Missing", under: root) }
    }
}
