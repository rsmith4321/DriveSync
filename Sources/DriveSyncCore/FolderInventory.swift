import Darwin
import Foundation

/// Read-only, per-folder byte totals for the same scope used by a backup.
public enum FolderInventory {
    private static let options = [
        "--config", Rclone.emptyConfig, "--no-mimetype", "--no-modtime",
        "--drive-skip-gdocs", "--drive-skip-shortcuts", "--contimeout", "20s", "--timeout", "30s",
        "--retries", "1", "--low-level-retries", "1", "--checkers", "2",
    ]

    /// List only immediate, in-scope local folders without reading their contents.
    public static func topLevelFolders(_ pair: FolderPair, cancelled: @escaping () -> Bool) throws -> [String] {
        try checkCancellation(cancelled)
        try PairRules.validate(pair)
        try SourceCheck.verify(pair)
        let buckets = try list(pair, target: pair.source, flags: ["--dirs-only"], environment: [:], cancelled: cancelled)
        try SourceCheck.verify(pair)
        try checkCancellation(cancelled)
        return buckets.keys.sorted()
    }

    public static func scan(_ pair: FolderPair, onDrive: Bool,
                            cancelled: @escaping () -> Bool) throws -> [String: Int64] {
        try checkCancellation(cancelled)
        try PairRules.validate(pair)
        if !onDrive { try SourceCheck.verify(pair) }
        let target = onDrive ? Engine.target(pair) : pair.source
        let environment = onDrive ? try Engine.environment(pair) : [:]

        // lsjson also accepts a file as its target. A destination that has
        // become a file is unavailable for a folder inventory.
        if onDrive {
            var root = Data()
            try readListing(["lsjson", target, "--stat"] + options, environment: environment, cancelled: cancelled) {
                guard root.count + $0.count <= 1_048_576 else { throw invalidListing() }
                root.append($0)
            }
            guard let entry = try? JSONDecoder().decode(Entry.self, from: root), entry.isDir else {
                throw fail("The Drive destination folder isn't available.")
            }
        }

        let buckets = try list(pair, target: target, flags: ["--recursive"], environment: environment, cancelled: cancelled)
        if !onDrive { try SourceCheck.verify(pair) }
        try checkCancellation(cancelled)
        // A successful whole-folder scan can have no entries at all.
        return buckets.isEmpty && pair.includeSubfolders.isEmpty ? ["": 0] : buckets
    }

    private static func list(_ pair: FolderPair, target: String, flags: [String], environment: [String: String],
                             cancelled: () -> Bool) throws -> [String: Int64] {
        let args = ["lsjson", target] + flags + options
            + Engine.filterRules(for: pair).flatMap { ["--filter", $0] }
        var inventory = Inventory()
        try readListing(args, environment: environment, cancelled: cancelled) { chunk in
            try inventory.consume(chunk)
        }
        guard inventory.state == .finished, inventory.pending.isEmpty else { throw invalidListing() }
        return inventory.buckets
    }

    private struct Entry: Decodable {
        let path: String
        let size: Int64
        let isDir: Bool

        enum CodingKeys: String, CodingKey {
            case path = "Path", size = "Size", isDir = "IsDir"
        }
    }

    private struct Inventory {
        enum State { case start, entries, finished }
        var state = State.start
        var pending = Data()
        var buckets: [String: Int64] = [:]
        let decoder = JSONDecoder()

        mutating func consume(_ chunk: Data) throws {
            // The bundled lsjson writes the opening bracket, one escaped JSON
            // object per line, and the closing bracket. Buffer only one record.
            for line in chunk.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() {
                pending.append(contentsOf: line)
                guard pending.count <= 1_048_576 else { throw invalidListing() }
                try parseLine()
                pending.removeAll(keepingCapacity: true)
            }
            if let lastNewline = chunk.lastIndex(of: 0x0A) {
                pending.append(contentsOf: chunk[chunk.index(after: lastNewline)...])
            } else {
                pending.append(chunk)
            }
            guard pending.count <= 1_048_576 else { throw invalidListing() }
        }

        mutating func parseLine() throws {
            if pending == Data([0x5B]), state == .start {
                state = .entries
                return
            }
            guard state == .entries else { throw invalidListing() }
            if pending == Data([0x5D]) {
                state = .finished
                return
            }
            if pending.last == 0x2C { pending.removeLast() }
            guard let entry = try? decoder.decode(Entry.self, from: pending), !entry.path.isEmpty else {
                throw invalidListing()
            }
            let top = entry.path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard !top[0].isEmpty else { throw invalidListing() }
            if entry.isDir {
                if top.count == 1 { buckets[String(top[0]), default: 0] += 0 }
                return
            }
            guard entry.size >= 0 else { throw invalidListing() }
            let bucket = top.count == 1 ? "" : String(top[0])
            let (size, overflow) = buckets[bucket, default: 0].addingReportingOverflow(entry.size)
            guard !overflow else { throw invalidListing() }
            buckets[bucket] = size
        }
    }

    private static func checkCancellation(_ cancelled: () -> Bool) throws {
        if cancelled() || Task.isCancelled { throw CancellationError() }
    }

    private static func invalidListing() -> Error {
        fail("DriveSync couldn't read a complete folder inventory.")
    }

    private static func readListing(_ arguments: [String], environment: [String: String],
                                    cancelled: () -> Bool, consume: (Data) throws -> Void) throws {
        try checkCancellation(cancelled)
        let process = Process()
        process.executableURL = try Paths.rclone()
        process.arguments = arguments
        process.environment = Rclone.baseEnvironment(environment)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }

        let fd = pipe.fileHandleForReading.fileDescriptor
        var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            try checkCancellation(cancelled)
            let ready = poll(&event, 1, 100)
            if ready == 0 || (ready == -1 && errno == EINTR) { continue }
            guard ready > 0, event.revents & Int16(POLLNVAL | POLLERR) == 0 else { throw invalidListing() }
            let count = read(fd, &buffer, buffer.count)
            if count == 0 { break }
            if count == -1 && errno == EINTR { continue }
            guard count > 0 else { throw invalidListing() }
            try consume(Data(buffer.prefix(count)))
        }

        // If the pipe closes before the process exits, keep honoring cancellation.
        while process.isRunning {
            try checkCancellation(cancelled)
            usleep(50_000)
        }
        try checkCancellation(cancelled)
        guard process.terminationStatus == 0 else { throw invalidListing() }
    }
}
