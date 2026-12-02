import Foundation
import Testing
@testable import DriveSyncCore

extension EngineTests {
    @Test func folderInventoryListsOnlyImmediateLocalFoldersInScope() throws {
        try write("root file", "Root.raw", in: source)
        try write("nested file", "Studio/Nested/Take.raw", in: source)
        try write("excluded", "Excluded/Keep.raw", in: source)
        try write("filtered", "Scratch/Keep.raw", in: source)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("空\nEmpty"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("Linked"),
                                                   withDestinationURL: source.appendingPathComponent("Studio"))
        var pair = FolderPair(source: source.path, remote: "unconfigured_local_preview", destination: "Archive",
                              excludedSubfolders: ["Excluded"], filters: ["- /Scratch/**"],
                              sourceIdentity: try SourceCheck.identify(source.path))
        // Use the same rclone-normalized keys as the recursive size inventory.
        let names = try FolderInventory.topLevelFolders(pair) { false }
        #expect(names == ["Studio", "空␊Empty"])
        #expect(names == Array(try FolderInventory.scan(pair, onDrive: false) { false }.keys).sorted().filter { !$0.isEmpty })
        pair.includeSubfolders = ["Studio"]
        #expect(try FolderInventory.topLevelFolders(pair) { false } == ["Studio"])
        #expect(throws: CancellationError.self) { try FolderInventory.topLevelFolders(pair) { true } }
    }

    @Test func folderInventoryMatchesBackupScopeAndCountsEmptyBuckets() throws {
        for root in [source, drive.appendingPathComponent("Archive/Photos")] {
            try inventoryFile("Røøt\nfile.raw", bytes: 7, under: root)
            try inventoryFile("Projects/Keep/subdir/take.raw", bytes: 11, under: root)
            try inventoryFile("Projects/Keep/skip.tmp", bytes: 13, under: root)
            try inventoryFile("Projects/Secret [draft]/private.raw", bytes: 17, under: root)
            try inventoryFile("Not selected/extra.raw", bytes: 19, under: root)
            try inventoryFile(".DS_Store", bytes: 23, under: root)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Empty"), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("Linked"),
                                                       withDestinationURL: root.appendingPathComponent("Projects"))
        }
        var pair = FolderPair(source: source.path, remote: "testdrive", destination: "Archive/Photos",
                              excludedSubfolders: ["Projects/Secret [draft]"],
                              filters: ["- *.tmp", "+ *.raw"], sourceIdentity: try SourceCheck.identify(source.path))
        for side in [false, true] {
            #expect(try FolderInventory.scan(pair, onDrive: side) { false } ==
                    ["": 7, "Projects": 11, "Not selected": 19, "Empty": 0])
        }

        pair.includeSubfolders = ["Projects", "Empty"]
        for side in [false, true] {
            #expect(try FolderInventory.scan(pair, onDrive: side) { false } == ["Projects": 11, "Empty": 0])
        }
    }

    @Test func folderInventoryReportsZeroForAnEmptyWholeFolderRoot() throws {
        let destination = drive.appendingPathComponent("Archive/Empty")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let pair = FolderPair(source: source.path, remote: "testdrive", destination: "Archive/Empty",
                              sourceIdentity: try SourceCheck.identify(source.path))
        #expect(try FolderInventory.scan(pair, onDrive: false) { false } == ["": 0])
        #expect(try FolderInventory.scan(pair, onDrive: true) { false } == ["": 0])
        #expect(try FolderInventory.topLevelFolders(pair) { false }.isEmpty)
    }

    @Test func folderInventoryStreamsAcrossMultipleReadBuffers() throws {
        let (_, pair) = try makePair()
        for index in 0..<240 {
            let name = String(repeating: "long-name-", count: 12) + "\(index).raw"
            try inventoryFile("Photos/" + name, bytes: 9, under: source)
        }
        #expect(try FolderInventory.scan(pair, onDrive: false) { false } == ["Photos": 2_160])
    }

    @Test func folderInventoryRejectsMissingDestinationAndChangedSource() throws {
        var pair = FolderPair(source: source.path, remote: "testdrive", destination: "Archive/missing",
                              sourceIdentity: try SourceCheck.identify(source.path))
        #expect(throws: DriveSyncError.self) { try FolderInventory.scan(pair, onDrive: true) { false } }
        try inventoryFile("Archive/not-a-directory", bytes: 7, under: drive)
        pair.destination = "Archive/not-a-directory"
        #expect(throws: DriveSyncError.self) { try FolderInventory.scan(pair, onDrive: true) { false } }
        try FileManager.default.moveItem(at: source, to: source.deletingLastPathComponent().appendingPathComponent("renamed"))
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        #expect(throws: DriveSyncError.self) { try FolderInventory.scan(pair, onDrive: false) { false } }
    }

    @Test func folderInventoryCancelsAnAlreadyLaunchedListing() throws {
        let pair = FolderPair(source: source.path, remote: "testdrive", destination: "Archive/Photos",
                              sourceIdentity: try SourceCheck.identify(source.path))
        #expect(throws: CancellationError.self) {
            var checks = 0
            return try FolderInventory.scan(pair, onDrive: false) {
                checks += 1
                return checks > 2
            }
        }
    }

    private func inventoryFile(_ path: String, bytes: Int, under root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 42, count: bytes).write(to: url)
    }
}
