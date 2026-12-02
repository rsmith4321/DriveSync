import Foundation

public enum RunControl: Equatable, Sendable {
    case run
    case pause(String)
    case cancel
}

/// Runs the bundled rclone as a child process.
enum Rclone {
    /// rclone gets no config file. Remotes come from environment variables built from the Keychain,
    /// so a token is never written to disk.
    static let emptyConfig = "/dev/null"

    static func baseEnvironment(_ extra: [String: String]) -> [String: String] {
        // Global RCLONE_* settings in the person's shell could change what a sync deletes.
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.uppercased().hasPrefix("RCLONE_") }
        for (key, value) in extra { env[key] = value }
        return env
    }

    struct Captured {
        var status: Int32
        var stdout: Data
        var stderr: Data
    }

    /// Runs rclone to completion and returns its output.
    static func capture(_ arguments: [String], environment: [String: String] = [:], timeout: TimeInterval = 300) throws -> Captured {
        let process = Process()
        process.executableURL = try Paths.rclone()
        process.arguments = arguments
        process.environment = baseEnvironment(environment)
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let group = DispatchGroup()
        var outData = Data(), errData = Data()
        group.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() > deadline || Task.isCancelled {
                process.terminate()
                break
            }
            usleep(50_000)
        }
        process.waitUntilExit()
        group.wait()
        return Captured(status: process.terminationStatus, stdout: outData, stderr: errData)
    }

    struct Streamed {
        var status: Int32
        var cancelled: Bool
    }

    /// Runs rclone with `--use-json-log`, passing each structured log record to `onRecord`.
    /// Raw rclone output is never shown or saved: provider errors can include account details.
    static func stream(_ arguments: [String], environment: [String: String],
                       control: () -> RunControl,
                       onPauseChange: (String?) -> Void,
                       onRecord: ([String: Any]) -> Void,
                       stillValid: () throws -> Void = {}) throws -> Streamed {
        let process = Process()
        process.executableURL = try Paths.rclone()
        process.arguments = arguments
        process.environment = baseEnvironment(environment)
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let lines = LineQueue()
        let reader = Thread {
            let fd = err.fileHandleForReading.fileDescriptor
            var buffer = [UInt8](repeating: 0, count: 65_536)
            var pending = Data()
            while true {
                let n = read(fd, &buffer, buffer.count)
                if n <= 0 { break }
                pending.append(buffer, count: n)
                while let newline = pending.firstIndex(of: 0x0A) {
                    lines.push(pending.subdata(in: pending.startIndex..<newline))
                    pending.removeSubrange(pending.startIndex...newline)
                }
            }
            if !pending.isEmpty { lines.push(pending) }
            lines.finish()
        }

        // Wait (without starting rclone) while paused before the first file.
        var paused: String?
        while true {
            switch control() {
            case .run: break
            case .cancel: return Streamed(status: -1, cancelled: true)
            case .pause(let reason):
                if paused != reason { paused = reason; onPauseChange(reason) }
                usleep(500_000)
                continue
            }
            break
        }
        if paused != nil { paused = nil; onPauseChange(nil) }
        try stillValid()

        try process.run()
        reader.start()
        var cancelled = false
        var lastCheck = Date()
        func drain() {
            for line in lines.popAll() {
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                    onRecord(object)
                }
            }
        }
        while process.isRunning {
            drain()
            if Date().timeIntervalSince(lastCheck) >= 1 {
                lastCheck = Date()
                do {
                    try stillValid()
                } catch {
                    if paused != nil { process.resume() }
                    process.terminate()
                    process.waitUntilExit()
                    throw error
                }
            }
            switch control() {
            case .cancel:
                if paused != nil { process.resume() }
                process.terminate()
                cancelled = true
            case .pause(let reason):
                if paused == nil { process.suspend() }
                if paused != reason { paused = reason; onPauseChange(reason) }
            case .run:
                if paused != nil { process.resume(); paused = nil; onPauseChange(nil) }
            }
            if cancelled { break }
            usleep(200_000)
        }
        process.waitUntilExit()
        lines.waitUntilFinished()
        drain()
        if paused != nil { onPauseChange(nil) }
        return Streamed(status: process.terminationStatus, cancelled: cancelled)
    }
}

private final class LineQueue: @unchecked Sendable {
    private var items: [Data] = []
    private var finished = false
    private let condition = NSCondition()

    func push(_ line: Data) {
        condition.lock(); items.append(line); condition.unlock()
    }

    func finish() {
        condition.lock(); finished = true; condition.broadcast(); condition.unlock()
    }

    func popAll() -> [Data] {
        condition.lock(); defer { condition.unlock() }
        let out = items
        items.removeAll(keepingCapacity: true)
        return out
    }

    func waitUntilFinished() {
        condition.lock()
        let deadline = Date().addingTimeInterval(5)
        while !finished && condition.wait(until: deadline) {}
        condition.unlock()
    }
}
