import Foundation
import Testing
@testable import DriveSyncCore

@Suite(.serialized)
struct StreamMemoryTests {
    private func line(_ level: String, _ message: String, object: String? = nil) -> Data {
        var record: [String: Any] = ["time": "2026-12-03T00:00:00-05:00", "level": level, "msg": message, "source": "x.go:1"]
        if let object { record["object"] = object }
        return try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    }

    @Test func dropsPerFileDebugLinesButKeepsTheOnesThatMatter() {
        #expect(!Rclone.wanted(line("debug", "Size and modification time the same", object: "a/b.jpg")))
        #expect(!Rclone.wanted(line("debug", "Unchanged skipping", object: "a/b.jpg")))
        #expect(Rclone.wanted(line("debug", "low level retry 1/10 (error googleapi: Error 403: rateLimitExceeded)", object: "pacer")))
        #expect(Rclone.wanted(line("debug", "Destination is newer than source, skipping", object: "a/b.jpg")))
        #expect(Rclone.wanted(line("info", "Copied (new)", object: "a/b.jpg")))
        #expect(Rclone.wanted(line("notice", "Skipped copy as --dry-run is set (size 2)", object: "a/b.jpg")))
        #expect(Rclone.wanted(line("error", "Failed to copy: googleapi: Error 403", object: "a/b.jpg")))
        #expect(Rclone.wanted(Data("not json".utf8)))
    }

    /// rclone's real key order puts "level" second, as in `{"time":…,"level":"debug",…}`.
    @Test func recognisesRcloneDebugLines() {
        let real = Data(#"{"time":"2026-12-02T23:43:35.582157-05:00","level":"debug","msg":"Unchanged skipping","object":"a/f1.txt","objectType":"*local.Object","source":"operations/operations.go:1851"}"#.utf8)
        #expect(!Rclone.wanted(real))
    }

    /// A backup over a large archive streams millions of log records. Each parsed record must be
    /// freed once it's handled, not kept until the run ends (the worker reached 1 GB that way).
    @Test func freesEachRecordOnceHandled() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = folder.appendingPathComponent("fake-rclone")
        let record = #"{"time":"2026-12-03T00:00:00-05:00","level":"info","msg":"Copied (new)","object":"Photos/2019/IMG_0001.CR2","size":12345678,"source":"operations/copy.go:368"}"#
        try "#!/bin/sh\nyes '\(record)' | head -n 20000 >&2\n".write(to: engine, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.path)

        final class Watch { weak var object: AnyObject? }
        var watches: [Watch] = []
        var records = 0
        let result = try Rclone.stream([], environment: [:], control: { .run }, onPauseChange: { _ in },
                                       onRecord: { record in
                                           records += 1
                                           if records % 1_000 == 0 {
                                               let watch = Watch()
                                               // The parsed file name itself (too long to be a tagged pointer).
                                               // The dictionary is copied when it becomes a Swift one.
                                               watch.object = record["object"] as AnyObject
                                               watches.append(watch)
                                           }
                                       }, engine: engine)
        #expect(result.status == 0)
        #expect(records == 20_000)
        #expect(watches.count == 20)
        let alive = watches.filter { $0.object != nil }.count
        #expect(alive == 0, "\(alive) of \(watches.count) parsed records were still in memory after the run")
    }

    @Test func clearsOnlyStaleCompareLeftovers() throws {
        let fm = FileManager.default
        let stale = fm.temporaryDirectory.appendingPathComponent("drivesync-\(UUID().uuidString).txt")
        let fresh = fm.temporaryDirectory.appendingPathComponent("drivesync-\(UUID().uuidString).txt")
        let folder = fm.temporaryDirectory.appendingPathComponent("drivesync-tests-\(UUID().uuidString)")
        try Data("+ a".utf8).write(to: stale)
        try Data("+ a".utf8).write(to: fresh)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { [stale, fresh, folder].forEach { try? fm.removeItem(at: $0) } }
        let old = Date().addingTimeInterval(-3 * 86_400)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: stale.path)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: folder.path)

        Engine.sweepTemporaryFiles()

        #expect(!fm.fileExists(atPath: stale.path))
        #expect(fm.fileExists(atPath: fresh.path))
        #expect(fm.fileExists(atPath: folder.path))
    }
}
