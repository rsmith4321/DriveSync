import Foundation

/// What is still waiting to upload, by folder, for one folder pair. The compare before a
/// backup fills it in; each confirmed upload takes its file out. "" is the whole pair.
public struct PendingFolders: Codable, Equatable, Sendable {
    public var runID: UUID
    public var pairID: UUID
    public var comparedAt: Date
    public var updatedAt: Date
    public var folders: [String: FolderTotals] = [:]

    public init(runID: UUID, pairID: UUID, comparedAt: Date = Date()) {
        self.runID = runID
        self.pairID = pairID
        self.comparedAt = comparedAt
        updatedAt = comparedAt
        folders[""] = FolderTotals()
    }

    public func left(in folder: String) -> FolderTotals { folders[folder] ?? FolderTotals() }

    mutating func add(_ path: String, size: Int64) {
        for folder in folderAncestors(of: path, includingSelf: false) {
            folders[folder, default: FolderTotals()].bytes += size
            folders[folder, default: FolderTotals()].files += 1
        }
    }

    /// A file outside the compared list (it changed since) leaves the totals alone.
    mutating func remove(_ path: String, size: Int64?) {
        let ancestors = folderAncestors(of: path, includingSelf: false)
        guard let parent = ancestors.last, (folders[parent]?.files ?? 0) > 0 else { return }
        for folder in ancestors {
            guard var totals = folders[folder] else { continue }
            totals.files = max(0, totals.files - 1)
            totals.bytes = max(0, totals.bytes - (size ?? 0))
            if totals.files == 0, !folder.isEmpty { folders[folder] = nil } else { folders[folder] = totals }
        }
        updatedAt = Date()
    }

    static func url(_ pairID: UUID) throws -> URL {
        try Paths.directory("pending").appendingPathComponent("\(pairID.uuidString).json")
    }

    public static func load(_ pairID: UUID) -> PendingFolders? {
        guard let url = try? url(pairID) else { return nil }
        return (try? JSON.read(PendingFolders.self, at: url)) ?? nil
    }

    /// When the file last changed, so a viewer can skip rereading an unchanged list.
    public static func modified(_ pairID: UUID) -> Date? {
        guard let url = try? url(pairID) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func save() {
        guard let url = try? Self.url(pairID) else { return }
        try? JSON.write(self, to: url)
    }
}
