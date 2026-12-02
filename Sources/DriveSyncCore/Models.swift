import Foundation

/// Update uploads new and changed files and never deletes on Drive.
/// Mirror also makes Drive match the Mac: files gone from the Mac are moved
/// out of the Drive folder into `_Replaced`, never deleted outright.
public enum SyncMode: String, Codable, Sendable, CaseIterable {
    case update, mirror

    public var label: String {
        switch self {
        case .update: "Update"
        case .mirror: "Mirror"
        }
    }
}

public struct SourceIdentity: Codable, Hashable, Sendable {
    public var path: String
    public var inode: UInt64
    public var device: Int32
    public var volumeUUID: String?
}

public struct FolderPair: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Absolute local folder path.
    public var source: String
    /// Name of a saved Google Drive connection.
    public var remote: String
    /// Folder inside Drive, without leading or trailing slashes.
    public var destination: String
    /// Top-level subfolders to include. Empty means everything.
    public var includeSubfolders: [String]
    /// Extra rclone filter rules, each starting with "+ " or "- ".
    public var filters: [String]
    public var sourceIdentity: SourceIdentity?
    /// Update (never deletes on Drive) or Mirror (Drive matches the Mac).
    public var mode: SyncMode

    public init(id: UUID = UUID(), name: String = "", source: String = "", remote: String = "",
                destination: String = "", includeSubfolders: [String] = [], filters: [String] = [],
                sourceIdentity: SourceIdentity? = nil, mode: SyncMode = .update) {
        self.id = id
        self.name = name
        self.source = source
        self.remote = remote
        self.destination = destination
        self.includeSubfolders = includeSubfolders
        self.filters = filters
        self.sourceIdentity = sourceIdentity
        self.mode = mode
    }

    enum CodingKeys: String, CodingKey {
        case id, name, source, remote, destination, includeSubfolders, filters, sourceIdentity, mode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        source = try c.decode(String.self, forKey: .source)
        remote = try c.decode(String.self, forKey: .remote)
        destination = try c.decode(String.self, forKey: .destination)
        includeSubfolders = try c.decodeIfPresent([String].self, forKey: .includeSubfolders) ?? []
        filters = try c.decodeIfPresent([String].self, forKey: .filters) ?? []
        sourceIdentity = try c.decodeIfPresent(SourceIdentity.self, forKey: .sourceIdentity)
        mode = try c.decodeIfPresent(SyncMode.self, forKey: .mode) ?? .update
    }

    public var displayName: String {
        name.isEmpty ? URL(fileURLWithPath: source).lastPathComponent : name
    }
}

public struct Schedule: Codable, Hashable, Sendable {
    public var enabled: Bool = false
    public var hour: Int = 3
    public var minute: Int = 0
    /// Stop starting new files after this many hours. Nil means run until done.
    public var windowHours: Double? = 6
    public var preventSleep: Bool = true
    public var pauseOnBattery: Bool = true
    public var pauseWhenBusy: Bool = true

    public init() {}

    public var timeText: String {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let date = Calendar.current.date(from: components) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

public struct Profile: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var pairs: [FolderPair]
    public var schedule: Schedule
    public var notify: Bool
    public var transfers: Int
    public var chunkSizeMB: Int

    public init(id: UUID = UUID(), name: String, pairs: [FolderPair] = [], schedule: Schedule = Schedule(),
                notify: Bool = true, transfers: Int = 8, chunkSizeMB: Int = 64) {
        self.id = id
        self.name = name
        self.pairs = pairs
        self.schedule = schedule
        self.notify = notify
        self.transfers = transfers
        self.chunkSizeMB = chunkSizeMB
    }

    enum CodingKeys: String, CodingKey { case id, name, pairs, schedule, notify, transfers, chunkSizeMB }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        pairs = try c.decodeIfPresent([FolderPair].self, forKey: .pairs) ?? []
        schedule = try c.decodeIfPresent(Schedule.self, forKey: .schedule) ?? Schedule()
        notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? true
        transfers = try c.decodeIfPresent(Int.self, forKey: .transfers) ?? 8
        chunkSizeMB = try c.decodeIfPresent(Int.self, forKey: .chunkSizeMB) ?? 64
    }
}

public struct CurrentFile: Codable, Hashable, Sendable {
    public var name: String
    public var bytes: Int64
    public var size: Int64
    public var percentage: Int
}

public struct TransferProgress: Codable, Hashable, Sendable {
    public var bytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var transfers: Int64 = 0
    public var totalTransfers: Int64 = 0
    public var checks: Int64 = 0
    public var listed: Int64 = 0
    public var deletes: Int64 = 0
    public var errors: Int64 = 0
    public var speed: Double = 0
    public var eta: Double?
    public var current: [CurrentFile] = []
    public var paused: Bool = false
    public var pauseReason: String?

    public init() {}

    public var fraction: Double? {
        totalBytes > 0 ? min(1, Double(bytes) / Double(totalBytes)) : nil
    }

    /// Adds the totals of a finished rclone step to this one (used when Mirror runs two steps).
    public func adding(_ other: TransferProgress) -> TransferProgress {
        var next = other
        next.bytes += bytes
        next.totalBytes += totalBytes
        next.transfers += transfers
        next.totalTransfers += totalTransfers
        next.checks += checks
        next.deletes += deletes
        next.errors += errors
        return next
    }
}

public enum RunState: String, Codable, Sendable {
    case pending, running, paused, complete, quota, timeLimit, cancelled, failed

    public var isActive: Bool { self == .pending || self == .running || self == .paused }

    public var label: String {
        switch self {
        case .pending: "Starting"
        case .running: "Uploading"
        case .paused: "Paused"
        case .complete: "Complete"
        case .quota: "Waiting for Google's daily limit"
        case .timeLimit: "Stopped at the time limit"
        case .cancelled: "Stopped"
        case .failed: "Needs a look"
        }
    }
}

public enum RunTrigger: String, Codable, Sendable {
    case manual, scheduled, commandLine, retry
}

public struct PairReport: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var source: String
    public var destination: String
    public var mode: SyncMode?
    public var state: RunState = .pending
    public var message: String?
    public var uploadedFiles: Int64 = 0
    public var uploadedBytes: Int64 = 0
    public var removedFiles: Int64 = 0
    public var errors: [String] = []
    public var progress: TransferProgress?
    /// What a dry run found still waiting after an incomplete run.
    public var remainingFiles: Int64?
    public var remainingBytes: Int64?
}

public struct RunReport: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var profileID: UUID
    public var profileName: String
    public var mode: SyncMode
    public var trigger: RunTrigger
    public var startedAt: Date
    public var finishedAt: Date?
    public var state: RunState
    public var message: String?
    public var resumeAt: Date?
    public var pairs: [PairReport]

    public var headline: String {
        switch state {
        case .complete: return "All backups complete"
        case .pending, .running, .paused: return state.label
        default:
            let detail = message ?? pairs.compactMap(\.message).first ?? state.label
            return "Needs a look: \(detail)"
        }
    }

    public var uploadedBytes: Int64 { pairs.reduce(0) { $0 + $1.uploadedBytes } }
    public var uploadedFiles: Int64 { pairs.reduce(0) { $0 + $1.uploadedFiles } }
    public var remainingBytes: Int64? {
        let values = pairs.compactMap(\.remainingBytes)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
    public var remainingFiles: Int64? {
        let values = pairs.compactMap(\.remainingFiles)
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// The progress for the pair that is uploading now, or the last pair that reported.
    public var liveProgress: TransferProgress? {
        pairs.first(where: { $0.state == .running || $0.state == .paused })?.progress
            ?? pairs.last(where: { $0.progress != nil })?.progress
    }
}

/// Google lets one account upload 750 GB a day. No API key or setting removes it.
public let googleDailyUploadLimit: Int64 = 750_000_000_000

public enum DriveSyncError: LocalizedError, Equatable {
    case message(String)

    public var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

func fail(_ text: String) -> DriveSyncError { .message(text) }
