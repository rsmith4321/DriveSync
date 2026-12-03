import Foundation
import Testing
@testable import DriveSyncCore

struct WholeFolderSelectionTests {
    @Test func updateIncludesFutureFoldersAndKeepsLiteralNestedExclusions() throws {
        try withFixture { fixture in
            let privateFolder = "Projects/Client, [private]"
            let previews = "Media/Previews"
            let keep = "Projects/Client, p"
            let add = try fixture.command(["add", "--profile", fixture.name, "--source", fixture.source.path,
                                           "--drive", "wholeselect:Archive/Studio",
                                           "--exclude-folder", privateFolder, "--exclude-folder", previews])
            try #require(add.code == 0, Comment(rawValue: add.error))
            let profile = try fixture.savedProfile()
            let pair = try #require(profile.pairs.first)
            #expect(pair.includeSubfolders.isEmpty)
            #expect(Set(pair.excludedSubfolders) == [privateFolder, previews])

            try fixture.put("included at the root", "Read me.txt")
            try fixture.put("a sibling that is not the literal exclusion", keep + "/Upload.txt")
            try fixture.put("first finished upload", "Projects/Deliverables/Finished.txt")
            try fixture.put("private source copy", privateFolder + "/Original.txt")
            try fixture.put("preview to ignore", previews + "/Proxy.txt")
            try fixture.put("an existing Drive copy to retain", privateFolder + "/Original.txt", in: fixture.archive)
            try fixture.put("Drive-only excluded file", previews + "/Old Proxy.txt", in: fixture.archive)

            let first = try fixture.run()
            #expect(first.state == .complete)
            #expect(first.uploadedFiles == 3)
            #expect(try fixture.contents("Read me.txt", in: fixture.archive) == "included at the root")
            #expect(try fixture.contents(keep + "/Upload.txt", in: fixture.archive) == "a sibling that is not the literal exclusion")
            #expect(try fixture.contents(privateFolder + "/Original.txt", in: fixture.archive) == "an existing Drive copy to retain")
            #expect(!fixture.exists(previews + "/Proxy.txt", in: fixture.archive))
            #expect(fixture.exists(previews + "/Old Proxy.txt", in: fixture.archive))

            try fixture.put("new nested sibling", "Projects/Future Work/Next.txt")
            try fixture.put("new top-level folder", "Future Campaign/Launch.txt")
            try fixture.put("new private child", privateFolder + "/Future/Secret.txt")
            try fixture.put("new preview child", previews + "/Next/Proxy.txt")

            let second = try fixture.run()
            #expect(second.state == .complete)
            #expect(second.uploadedFiles == 2)
            #expect(fixture.exists("Projects/Future Work/Next.txt", in: fixture.archive))
            #expect(fixture.exists("Future Campaign/Launch.txt", in: fixture.archive))
            #expect(!fixture.exists(privateFolder + "/Future/Secret.txt", in: fixture.archive))
            #expect(!fixture.exists(previews + "/Next/Proxy.txt", in: fixture.archive))
        }
    }

    @Test func compareAndReviewedMirrorRetainDestinationCopiesOfADisappearedExcludedFolder() throws {
        try withFixture { fixture in
            let excluded = "Campaign/Private [RAW]"
            let add = try fixture.command(["add", "--profile", fixture.name, "--source", fixture.source.path,
                                           "--drive", "wholeselect:Archive/Studio", "--mirror", "--exclude-folder", excluded])
            try #require(add.code == 0, Comment(rawValue: add.error))
            let profile = try fixture.savedProfile()
            let pair = try #require(profile.pairs.first)
            #expect(pair.mode == .mirror)
            try fixture.put("always ignored", excluded + "/Private.txt")
            try fixture.put("kept on Drive", excluded + "/Private.txt", in: fixture.archive)
            try fixture.put("additional excluded Drive file", excluded + "/Archive Only.txt", in: fixture.archive)
            try FileManager.default.removeItem(at: fixture.source.appendingPathComponent(excluded))
            try fixture.put("ordinary new file", "Campaign/Launch.txt")
            try fixture.put("eligible for archive", "Campaign/Outdated.txt", in: fixture.archive)
            try fixture.put("legacy historical version", excluded + "/Previously Archived.txt", in: fixture.legacyVersions)

            let preview = try fixture.command(["compare", "--profile", fixture.name])
            try #require(preview.code == 0, Comment(rawValue: preview.error))
            #expect(preview.output.split(separator: "\n").contains { $0.contains("To remove:") && $0.contains("1 files") })
            #expect(!preview.output.contains("Mirror is held back"))

            let approved = Engine.digest(pair: pair, removals: ["Campaign/Outdated.txt"])
            let job = try RunStore.makeJob(profile, mode: .mirror, trigger: .manual, approvals: [pair.id: approved])
            try fixture.write(job, at: "runtime/job-\(job.report.id.uuidString).json")
            try fixture.write(job.report, at: "runtime/active.json")
            let worker = try fixture.command(["__worker", job.report.id.uuidString])
            try #require(worker.code == 0, Comment(rawValue: worker.error))
            let report = try fixture.report()
            #expect(report.id == job.report.id)
            #expect(report.state == .complete)
            #expect(report.pairs.first?.removedFiles == 1)
            #expect(try fixture.contents(excluded + "/Private.txt", in: fixture.archive) == "kept on Drive")
            #expect(fixture.exists(excluded + "/Archive Only.txt", in: fixture.archive))
            #expect(fixture.exists("Campaign/Launch.txt", in: fixture.archive))
            #expect(!fixture.exists("Campaign/Outdated.txt", in: fixture.archive))
            #expect(try fixture.contents(excluded + "/Previously Archived.txt", in: fixture.legacyVersions) == "legacy historical version")
            #expect(try fixture.filesUnderVersions().isEmpty)
        }
    }

    @Test func pendingRetryRefusesToUseSnapshotAfterExclusionsChange() throws {
        try withFixture { fixture in
            let add = try fixture.command(["add", "--profile", fixture.name, "--source", fixture.source.path,
                                           "--drive", "wholeselect:Archive/Studio", "--exclude-folder", "Previously Private"])
            try #require(add.code == 0, Comment(rawValue: add.error))
            var saved = try fixture.savedProfile()
            var retry = try RunStore.makeJob(saved, mode: .update, trigger: .scheduled, approvals: [:])
            retry.report.state = .quota
            retry.report.resumeAt = Date().addingTimeInterval(-60)
            try fixture.write(retry, at: "retries/\(saved.id.uuidString).json")
            try fixture.write(retry.report, at: "runtime/active.json")

            try fixture.put("freshly excluded source data", "Projects/Private/Should Not Upload.txt")
            try fixture.put("ordinary source data", "Projects/Public/Publish.txt")
            saved.pairs[0].excludedSubfolders.append("Projects/Private")
            try fixture.write(saved, at: "profiles/\(saved.id.uuidString).json")
            let waiting = try fixture.command(["status"])
            #expect(waiting.output.contains("A fresh backup is needed"))
            #expect(!waiting.output.contains("Next retry"))

            let retryCommand = try fixture.command(["__nightly", saved.id.uuidString])
            try #require(retryCommand.code == 0, Comment(rawValue: retryCommand.error))
            let report = try fixture.report()
            #expect(report.id == retry.report.id)
            #expect(report.state == .cancelled)
            #expect(report.backupSettingsChanged == true)
            #expect(report.message?.contains("backup's folders changed") == true)
            #expect(!fixture.exists("Projects/Private/Should Not Upload.txt", in: fixture.archive))
            #expect(!fixture.exists("Projects/Public/Publish.txt", in: fixture.archive))

            let next = try fixture.run()
            #expect(next.state == .complete)
            #expect(next.uploadedFiles == 1)
            #expect(!fixture.exists("Projects/Private/Should Not Upload.txt", in: fixture.archive))
            #expect(fixture.exists("Projects/Public/Publish.txt", in: fixture.archive))
        }
    }

    @Test func saveWarningOnlyAppliesToFolderPairsInTheRunSnapshot() throws {
        let first = FolderPair(source: "/first", remote: "local", destination: "First")
        let second = FolderPair(source: "/second", remote: "local", destination: "Second")
        var current = Profile(name: "Backup")
        current.pairs = [first, second]
        var single = current
        single.pairs = [first]
        var job = try RunStore.makeJob(single, mode: .update, trigger: .manual, approvals: [:])
        job.onlyPair = first.id

        var proposed = current
        proposed.name = "Renamed"
        proposed.pairs[0].name = "Display name"
        proposed.schedule.hour = 8
        proposed.pairs[1].excludedSubfolders = ["Private"]
        #expect(!RunStore.settingsChangeAffects(job, from: current, to: proposed))

        proposed.pairs[0].excludedSubfolders = ["Drafts"]
        #expect(RunStore.settingsChangeAffects(job, from: current, to: proposed))
        #expect(!RunStore.settingsChangeAffects(job, from: proposed, to: current))

        job.onlyPair = nil // Legacy one-pair manual retry.
        #expect(RunStore.settingsChangeAffects(job, from: current, to: proposed))
        proposed.pairs.removeFirst()
        #expect(RunStore.settingsChangeAffects(job, from: current, to: proposed))

        let full = try RunStore.makeJob(current, mode: .update, trigger: .scheduled, approvals: [:])
        proposed = current
        proposed.pairs.append(FolderPair(source: "/third", remote: "local", destination: "Third"))
        #expect(RunStore.settingsChangeAffects(full, from: current, to: proposed))
    }

    @Test func missingExclusionArgumentCannotSaveAnUnrestrictedPair() throws {
        try withFixture { fixture in
            let args = ["add", "--profile", fixture.name, "--source", fixture.source.path, "--drive", "wholeselect:Archive/Studio"]
            for invalid in [[], ["Drafts/../Public"], ["--mirror"]] {
                let result = try fixture.command(args + ["--exclude-folder"] + invalid)
                #expect(result.code != 0)
            }
            let list = try fixture.command(["list"])
            #expect(list.code == 0)
            #expect(list.output.isEmpty)
        }
    }

    private func withFixture(_ test: (Fixture) throws -> Void) throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try test(fixture)
    }

    private struct Fixture {
        let root: URL
        let binary: URL
        let engine: URL
        let name = "Studio Backup"
        var state: URL { root.appendingPathComponent("State") }
        var source: URL { root.appendingPathComponent("Source") }
        var drive: URL { root.appendingPathComponent("Drive") }
        var archive: URL { drive.appendingPathComponent("Archive/Studio") }
        var legacyVersions: URL { drive.appendingPathComponent("Archive/_Replaced/2026-10-01/Studio") }

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("drivesync-whole-folder-\(UUID())")
            binary = try builtDriveSyncExecutable()
            var package = URL(fileURLWithPath: #filePath)
            for _ in 0..<3 { package.deleteLastPathComponent() }
            engine = package.appendingPathComponent("Vendor/rclone")
            try #require(FileManager.default.isExecutableFile(atPath: engine.path))
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        }

        func command(_ arguments: [String]) throws -> (code: Int32, output: String, error: String) {
            let process = Process()
            let output = Pipe(), error = Pipe()
            process.executableURL = binary
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            environment["DRIVESYNC_HOME"] = state.path
            environment["DRIVESYNC_RCLONE"] = engine.path
            environment["DRIVESYNC_EXECUTABLE"] = binary.path
            environment["DRIVESYNC_TEST_REMOTE_WHOLESELECT"] = drive.path
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = error
            try process.run()
            let deadline = Date().addingTimeInterval(15)
            while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                Issue.record("DriveSync worker exceeded the fixture timeout")
            }
            return (process.terminationStatus,
                    String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                    String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }

        func run() throws -> RunReport {
            let result = try command(["run", "--profile", name, "--json"])
            try #require(result.code == 0, Comment(rawValue: result.error + result.output))
            return try JSON.decoder.decode(RunReport.self, from: Data(result.output.utf8))
        }

        func savedProfile() throws -> Profile {
            let directory = state.appendingPathComponent("profiles")
            let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let entry = try #require(entries.first)
            let profile = try JSON.read(Profile.self, at: entry)
            return try #require(profile)
        }

        func report() throws -> RunReport {
            let value = try JSON.read(RunReport.self, at: state.appendingPathComponent("runtime/active.json"))
            return try #require(value)
        }

        func put(_ text: String, _ path: String, in base: URL? = nil) throws {
            let item = (base ?? source).appendingPathComponent(path)
            try FileManager.default.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: item)
        }

        func contents(_ path: String, in base: URL) throws -> String {
            try String(contentsOf: base.appendingPathComponent(path), encoding: .utf8)
        }

        func exists(_ path: String, in base: URL) -> Bool {
            FileManager.default.fileExists(atPath: base.appendingPathComponent(path).path)
        }

        func write<T: Encodable>(_ value: T, at path: String) throws {
            let url = state.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSON.write(value, to: url)
        }

        func filesUnderVersions() throws -> [URL] {
            let versions = drive.appendingPathComponent("Archive/_Replaced/Versions")
            guard FileManager.default.fileExists(atPath: versions.path) else { return [] }
            let contents = try #require(FileManager.default.enumerator(at: versions, includingPropertiesForKeys: [.isRegularFileKey]))
            return try contents.compactMap { entry in
                guard let url = entry as? URL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return nil }
                return url
            }
        }
    }
}
