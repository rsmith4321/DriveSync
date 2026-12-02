import CryptoKit
import Foundation

public enum ItemStatus: String, Codable, Sendable, CaseIterable {
    case new, changed, same, onlyOnDrive

    public var label: String {
        switch self {
        case .new: "New"
        case .changed: "Changed"
        case .same: "Same"
        case .onlyOnDrive: "Only on Drive"
        }
    }
}

public struct Tally: Codable, Hashable, Sendable {
    public var files: Int64 = 0
    public var bytes: Int64 = 0
    public init(files: Int64 = 0, bytes: Int64 = 0) { self.files = files; self.bytes = bytes }
}

public struct StatusTallies: Codable, Hashable, Sendable {
    public var new = Tally(), changed = Tally(), same = Tally(), onlyOnDrive = Tally()
    public init() {}

    public subscript(status: ItemStatus) -> Tally {
        get {
            switch status { case .new: new; case .changed: changed; case .same: same; case .onlyOnDrive: onlyOnDrive }
        }
        set {
            switch status {
            case .new: new = newValue
            case .changed: changed = newValue
            case .same: same = newValue
            case .onlyOnDrive: onlyOnDrive = newValue
            }
        }
    }

    public var upload: Tally { Tally(files: new.files + changed.files, bytes: new.bytes + changed.bytes) }
    public var hasDifferences: Bool { new.files + changed.files + onlyOnDrive.files > 0 }
}

/// One folder or file in the Compare tree. Files that are the same on both sides are
/// only counted, so a 750,000-file archive stays light.
public struct CompareNode: Identifiable, Hashable, Sendable {
    public var id: String { path.isEmpty ? "/" : path }
    public var name: String
    public var path: String
    public var isFolder: Bool
    public var status: ItemStatus?
    public var size: Int64?
    public var tallies: StatusTallies
    public var children: [CompareNode]?
    /// Files not listed because the folder has very many differences.
    public var hiddenFiles: Int64 = 0
}

public struct CompareResult: Hashable, Sendable {
    public var pairID: UUID
    public var date: Date
    public var root: CompareNode
    public var tallies: StatusTallies { root.tallies }
    /// Drive files that a Mirror would move to `_Replaced`, in order.
    public var removals: [String]
    public var removalDigest: String
    public var mirrorReady: Bool
    public var mirrorBlockedReason: String?
}

struct PairOutcome {
    var state: RunState
    var message: String?
    var progress: TransferProgress
    var uploadedFiles: Int64 = 0
    var uploadedBytes: Int64 = 0
    var removedFiles: Int64 = 0
    var errors: [String] = []
}

public enum Engine {
    static let maxMirrorRemovals = 10_000
    /// A Mirror run nobody reviewed (nightly, Back Up Now, the command line) removes at most
    /// this many files. Above it, the person reviews the list from Compare first.
    public static let unattendedRemovalLimit = 1_000
    static let maxFilesPerFolder = 1_000

    public static let defaultExcludes = [
        "- .DS_Store", "- ._*", "- Icon?", "- .Spotlight-V100/**", "- .Trashes/**", "- .fseventsd/**",
        "- .TemporaryItems/**", "- /\(PairRules.reserved)/**",
    ]

    static func escapeGlob(_ text: String) -> String {
        var out = ""
        for ch in text {
            if "*?[]{}\\".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    public static func filterRules(for pair: FolderPair) -> [String] {
        var rules = defaultExcludes + pair.filters
        if !pair.includeSubfolders.isEmpty {
            rules += pair.includeSubfolders.sorted().map { "+ /\(escapeGlob($0))/**" }
            rules.append("- *")
        }
        return rules
    }

    static func commonArguments(_ profile: Profile, logLevel: String = "INFO") -> [String] {
        [
            "--config", Rclone.emptyConfig,
            "--use-json-log", "--log-level", logLevel,
            "--stats", "1s", "--stats-log-level", "NOTICE", "--stats-file-name-length", "0",
            "--fast-list", "--transfers", String(profile.transfers), "--checkers", String(max(8, profile.transfers * 2)),
            "--drive-chunk-size", "\(profile.chunkSizeMB)M",
            "--drive-stop-on-upload-limit", "--drive-skip-gdocs", "--drive-skip-shortcuts",
            // Recreate the whole folder tree on Drive, including folders that are still empty.
            "--create-empty-src-dirs",
        ]
    }

    static func target(_ pair: FolderPair) -> String { "\(pair.remote):\(pair.destination)" }

    static func environment(_ pair: FolderPair) throws -> [String: String] {
        try Connections.environment(for: pair.remote)
    }

    // MARK: Compare

    public static func compare(_ pair: FolderPair, profile: Profile,
                               control: @escaping () -> RunControl = { .run },
                               progress: (TransferProgress) -> Void = { _ in }) throws -> CompareResult {
        try PairRules.validate(pair)
        try SourceCheck.verify(pair)
        let env = try environment(pair)
        let combined = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-\(UUID().uuidString).txt")
        defer { JSON.remove(combined) }
        var sizes: [String: Int64] = [:]
        var removalRecords = 0
        var duplicates = false
        var log = LogReader()
        let args = ["sync", pair.source, target(pair), "--dry-run", "--combined", combined.path]
            + commonArguments(profile, logLevel: "NOTICE")
            + filterRules(for: pair).flatMap { ["--filter", $0] }
        let result = try Rclone.stream(args, environment: env, control: control, onPauseChange: { _ in }, onRecord: { record in
            log.observe(record)
            if record["stats"] != nil { progress(log.progress) }
            let message = (record["msg"] as? String ?? "").lowercased()
            if message.contains("duplicate object") || message.contains("duplicate directory") { duplicates = true }
            guard let skipped = record["skipped"] as? String, let object = record["object"] as? String else { return }
            let size = (record["size"] as? NSNumber)?.int64Value ?? 0
            if skipped == "copy" || skipped == "delete" { sizes[object] = size }
            if skipped == "delete" { removalRecords += 1 }
        }, stillValid: { try SourceCheck.verify(pair) })
        if result.cancelled { throw fail("Compare was stopped.") }
        guard result.status == 0 else {
            throw fail(log.diagnostic ?? "Compare couldn't finish (rclone exit \(result.status)). Check the connection and folders.")
        }
        return try buildResult(pair: pair, combined: combined, sizes: sizes, removalRecords: removalRecords, duplicates: duplicates)
    }

    static func buildResult(pair: FolderPair, combined: URL, sizes: [String: Int64], removalRecords: Int, duplicates: Bool) throws -> CompareResult {
        let builder = TreeBuilder(name: pair.displayName, path: "")
        var removals: [String] = []
        guard let handle = FileHandle(forReadingAtPath: combined.path) else {
            throw fail("Compare couldn't read its results.")
        }
        defer { try? handle.close() }
        var pending = Data()
        func handleLine(_ data: Data) throws {
            guard !data.isEmpty else { return }
            guard let line = String(data: data, encoding: .utf8), line.count > 2,
                  line[line.index(after: line.startIndex)] == " " else {
                throw fail("Compare found a file name it can't read (it may contain a line break).")
            }
            let path = String(line.dropFirst(2))
            let status: ItemStatus
            switch line.first {
            case "+": status = .new
            case "*": status = .changed
            case "=": status = .same
            case "-": status = .onlyOnDrive; removals.append(path)
            case "!": throw fail("rclone couldn't compare one or more files. Try Compare again.")
            default: throw fail("Compare found an entry it doesn't understand.")
            }
            builder.add(path: path, status: status, size: status == .same ? nil : sizes[path])
        }
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            pending.append(chunk)
            var start = pending.startIndex
            while let newline = pending[start...].firstIndex(of: 0x0A) {
                try handleLine(pending.subdata(in: start..<newline))
                start = pending.index(after: newline)
            }
            pending.removeSubrange(pending.startIndex..<start)
        }
        try handleLine(pending)

        let root = builder.build()
        // rclone checks files in parallel, so its output order varies between runs.
        removals.sort()
        var blocked: String?
        if duplicates {
            blocked = "Drive has two files with the same name in one folder. Mirror is off until that's fixed in Drive."
        } else if removals.count != removalRecords {
            blocked = "Some file names couldn't be matched exactly, so Mirror is off for this pair."
        } else if removals.count > maxMirrorRemovals {
            blocked = "More than \(maxMirrorRemovals.formatted()) files would be removed. Mirror is off to protect the archive; check that the right folder is selected."
        } else if !removals.isEmpty && root.tallies.same.files + root.tallies.upload.files == 0 {
            blocked = "The local folder looks empty, so Mirror would remove everything on Drive. Check that the right folder and drive are connected."
        }
        return CompareResult(pairID: pair.id, date: Date(), root: root, removals: removals,
                             removalDigest: digest(pair: pair, removals: removals),
                             mirrorReady: blocked == nil, mirrorBlockedReason: blocked)
    }

    static func digest(pair: FolderPair, removals: [String]) -> String {
        var hasher = SHA256()
        for part in [pair.id.uuidString, pair.source, pair.remote, pair.destination] + filterRules(for: pair) {
            hasher.update(data: Data(part.utf8)); hasher.update(data: Data([0]))
        }
        for path in removals { hasher.update(data: Data(path.utf8)); hasher.update(data: Data([1])) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Copy and Mirror

    static func run(_ pair: FolderPair, profile: Profile, mode: SyncMode, approvedDigest: String?, deadline: Date?,
                    control: @escaping () -> RunControl, progress: @escaping (TransferProgress) -> Void) throws -> PairOutcome {
        try PairRules.validate(pair)
        try SourceCheck.verify(pair)
        let env = try environment(pair)
        var removals: [String] = []
        var heldBack: String?
        if mode == .mirror {
            let fresh = try compare(pair, profile: profile, control: control, progress: progress)
            if let approvedDigest {
                guard fresh.mirrorReady else { throw fail(fresh.mirrorBlockedReason ?? "Mirror is off for this pair.") }
                guard fresh.removalDigest == approvedDigest else {
                    throw fail("The list of files Mirror would remove has changed since you reviewed it. Compare again and review it.")
                }
                removals = fresh.removals
            } else if !fresh.mirrorReady {
                heldBack = fresh.mirrorBlockedReason ?? "Mirror is off for this pair."
            } else if fresh.removals.count > unattendedRemovalLimit {
                heldBack = "\(fresh.removals.count.formatted()) files would be removed, more than the \(unattendedRemovalLimit.formatted()) a Mirror run removes on its own. Compare this pair and review the list to remove them."
            } else {
                removals = fresh.removals
            }
        }
        let backup = "\(pair.remote):\(PairRules.backupPath(for: pair.destination))"
        var args = ["copy", pair.source, target(pair), "--backup-dir", backup] + commonArguments(profile)
            + filterRules(for: pair).flatMap { ["--filter", $0] }
        if let deadline {
            let seconds = Int(deadline.timeIntervalSinceNow)
            if seconds < 1 {
                return PairOutcome(state: .timeLimit, message: "The time limit was reached before this pair started.", progress: TransferProgress())
            }
            args += ["--max-duration", "\(seconds)s", "--cutoff-mode", "soft"]
        }
        var outcome = try step(args, env: env, pair: pair, control: control, progress: progress)
        if outcome.state == .complete, let heldBack {
            outcome.state = .failed
            outcome.message = "New and changed files uploaded, but nothing was removed from Drive. \(heldBack)"
            return outcome
        }
        guard outcome.state == .complete, !removals.isEmpty else { return outcome }

        // Remove only the reviewed files. A file that came back on the Mac since Compare is kept.
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-remove-\(UUID().uuidString)")
        defer { JSON.remove(list) }
        var data = Data()
        for path in removals { data.append(Data(path.utf8)); data.append(0) }
        try data.write(to: list)
        let first = outcome
        let syncArgs = ["sync", pair.source, target(pair), "--files-from0", list.path, "--delete-after",
                        "--max-delete", String(removals.count), "--backup-dir", backup] + commonArguments(profile)
        var second = try step(syncArgs, env: env, pair: pair, control: control) { next in
            progress(first.progress.adding(next))
        }
        second.progress = first.progress.adding(second.progress)
        second.uploadedFiles += first.uploadedFiles
        second.uploadedBytes += first.uploadedBytes
        second.errors = first.errors + second.errors
        outcome = second
        return outcome
    }

    private static func step(_ args: [String], env: [String: String], pair: FolderPair,
                             control: @escaping () -> RunControl, progress: @escaping (TransferProgress) -> Void) throws -> PairOutcome {
        var log = LogReader()
        let result = try Rclone.stream(args, environment: env, control: control, onPauseChange: { reason in
            log.progress.paused = reason != nil
            log.progress.pauseReason = reason
            progress(log.progress)
        }, onRecord: { record in
            log.observe(record)
            if record["stats"] != nil { progress(log.progress) }
        }, stillValid: { try SourceCheck.verify(pair) })
        var outcome = PairOutcome(state: .complete, progress: log.progress, uploadedFiles: log.copiedFiles,
                                  uploadedBytes: log.copiedBytes, removedFiles: log.deletedFiles, errors: log.errors)
        if result.cancelled {
            outcome.state = .cancelled
            outcome.message = "Stopped."
        } else if result.status == 10 || log.durationLimit {
            outcome.state = .timeLimit
            outcome.message = "The time limit was reached. The next run continues where this one stopped."
        } else if log.quota {
            outcome.state = .quota
            outcome.message = "Google's daily upload limit (750 GB) was reached."
        } else if result.status != 0 {
            outcome.state = .failed
            outcome.message = log.diagnostic ?? "Some files didn't upload (rclone exit \(result.status)). The next run tries them again."
        }
        return outcome
    }

    /// Counts what is still waiting to upload (a dry run), for the morning report.
    static func remaining(_ pair: FolderPair, profile: Profile, control: @escaping () -> RunControl) throws -> Tally {
        try SourceCheck.verify(pair)
        let env = try environment(pair)
        var tally = Tally()
        let args = ["copy", pair.source, target(pair), "--dry-run"] + commonArguments(profile, logLevel: "NOTICE")
            + filterRules(for: pair).flatMap { ["--filter", $0] }
        let result = try Rclone.stream(args, environment: env, control: control, onPauseChange: { _ in }, onRecord: { record in
            if record["skipped"] as? String == "copy" {
                tally.files += 1
                tally.bytes += (record["size"] as? NSNumber)?.int64Value ?? 0
            }
        })
        guard result.status == 0, !result.cancelled else { throw fail("Couldn't count the remaining files.") }
        return tally
    }
}

final class TreeBuilder {
    let name: String
    let path: String
    var folders: [String: TreeBuilder] = [:]
    var files: [CompareNode] = []
    var hidden: Int64 = 0
    var tallies = StatusTallies()

    init(name: String, path: String) { self.name = name; self.path = path }

    func add(path: String, status: ItemStatus, size: Int64?) {
        var node = self
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        for (index, part) in parts.enumerated() {
            node.tallies[status].files += 1
            node.tallies[status].bytes += size ?? 0
            if index == parts.count - 1 {
                guard status != .same else { return }
                if node.files.count < Engine.maxFilesPerFolder {
                    var tally = StatusTallies()
                    tally[status] = Tally(files: 1, bytes: size ?? 0)
                    node.files.append(CompareNode(name: String(part), path: path, isFolder: false, status: status,
                                                  size: size, tallies: tally, children: nil))
                } else {
                    node.hidden += 1
                }
                return
            }
            let key = String(part)
            if let next = node.folders[key] {
                node = next
            } else {
                let childPath = node.path.isEmpty ? key : node.path + "/" + key
                let next = TreeBuilder(name: key, path: childPath)
                node.folders[key] = next
                node = next
            }
        }
    }

    func build() -> CompareNode {
        let folderNodes = folders.values.map { $0.build() }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fileNodes = files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let children = folderNodes + fileNodes
        return CompareNode(name: name, path: path, isFolder: true, status: nil, size: nil, tallies: tallies,
                           children: children.isEmpty ? nil : children, hiddenFiles: hidden)
    }
}

/// Turns rclone's JSON log records into progress, counts and plain-language errors.
struct LogReader {
    var progress = TransferProgress()
    var quota = false
    var durationLimit = false
    var diagnostic: String?
    var errors: [String] = []
    var copiedFiles: Int64 = 0
    var copiedBytes: Int64 = 0
    var deletedFiles: Int64 = 0

    mutating func observe(_ record: [String: Any]) {
        if let stats = record["stats"] as? [String: Any] {
            let paused = progress.paused, reason = progress.pauseReason
            progress = Self.progress(from: stats)
            progress.paused = paused
            progress.pauseReason = reason
        }
        let message = (record["msg"] as? String) ?? ""
        let lower = message.lowercased()
        let level = (record["level"] as? String) ?? ""
        let object = record["object"] as? String
        if level == "info", object != nil, lower.hasPrefix("copied (") {
            copiedFiles += 1
            copiedBytes += (record["size"] as? NSNumber)?.int64Value ?? 0
        }
        if level == "info", object != nil, lower == "moved into backup dir" || lower == "deleted" {
            deletedFiles += 1
        }
        if lower.contains("max transfer duration reached") || lower.contains("max duration reached") {
            durationLimit = true
        }
        guard ["error", "critical", "fatal"].contains(level) else { return }
        if lower.contains("upload limit") || lower.contains("uploadlimitexceeded") || lower.contains("userratelimitexceeded") {
            quota = true
            return
        }
        let plain = Self.plain(lower)
        if diagnostic == nil, let plain { diagnostic = plain }
        if errors.count < 50 {
            let line = [object.map { "“\($0)”" }, plain ?? Self.trimmed(message)].compactMap { $0 }.joined(separator: ": ")
            if !errors.contains(line) { errors.append(line) }
        }
    }

    static func trimmed(_ message: String) -> String {
        let firstLine = message.split(separator: "\n").first.map(String.init) ?? message
        return firstLine.count > 200 ? String(firstLine.prefix(200)) + "…" : firstLine
    }

    static func plain(_ lower: String) -> String? {
        if lower.contains("invalid_grant") || lower.contains("token has been expired or revoked")
            || lower.contains("failed to refresh token") || lower.contains("invalid credentials") {
            return "Google sign-in has expired. Reconnect this Google Drive account in Connections."
        }
        if lower.contains("storagequotaexceeded") || lower.contains("storage quota") {
            return "Google Drive is full. Free up space or add storage, then run again."
        }
        if lower.contains("permission denied") || lower.contains("operation not permitted") {
            return "DriveSync couldn't read a file on the Mac. Check Full Disk Access in System Settings → Privacy & Security."
        }
        if lower.contains("insufficientpermissions") || lower.contains("insufficientfilepermissions") || lower.contains("forbidden") {
            return "This connection isn't allowed to change that Drive folder. Use a connection with full Drive access, or pick a folder DriveSync made."
        }
        if lower.contains("no such host") || lower.contains("network is unreachable") || lower.contains("timeout")
            || lower.contains("connection reset") || lower.contains("dial tcp") {
            return "The internet connection dropped. The next run picks up where this one stopped."
        }
        if lower.contains("directory not found") {
            return "A folder couldn't be found. Check that the local drive is connected."
        }
        return nil
    }

    static func progress(from stats: [String: Any]) -> TransferProgress {
        func int(_ key: String) -> Int64 { (stats[key] as? NSNumber)?.int64Value ?? 0 }
        var p = TransferProgress()
        p.bytes = int("bytes")
        p.totalBytes = int("totalBytes")
        p.transfers = int("transfers")
        p.totalTransfers = int("totalTransfers")
        p.checks = int("checks")
        p.listed = int("listed")
        p.deletes = int("deletes")
        p.errors = int("errors")
        p.speed = (stats["speed"] as? NSNumber)?.doubleValue ?? 0
        p.eta = (stats["eta"] as? NSNumber)?.doubleValue
        if let transferring = stats["transferring"] as? [[String: Any]] {
            p.current = transferring.prefix(16).map { item in
                CurrentFile(name: item["name"] as? String ?? "",
                            bytes: (item["bytes"] as? NSNumber)?.int64Value ?? 0,
                            size: (item["size"] as? NSNumber)?.int64Value ?? 0,
                            percentage: (item["percentage"] as? NSNumber)?.intValue ?? 0)
            }
        }
        return p
    }
}
