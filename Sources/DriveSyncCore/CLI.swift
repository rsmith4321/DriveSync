import Foundation

/// `drivesync` command-line mode. The app binary handles these when it is
/// started with a command as its first argument.
public enum CLI {
    static let commands: Set<String> = [
        "run", "status", "report", "compare", "list", "add", "mode", "pause", "resume", "stop", "import-remote", "help",
        "--help", "-h", "__worker", "__nightly", "__retry",
    ]

    public static func handles(_ args: [String]) -> Bool {
        guard let first = args.dropFirst().first else { return false }
        return commands.contains(first)
    }

    static let usage = """
    Usage: drivesync <command> [options]

      run --profile NAME          Back up now (each pair in its Update or Mirror mode) and
                                  wait. Uses the backup's time limit. Exit 0 when complete.
      compare --profile NAME      Show what would upload or be removed (dry run). Changes nothing.
      status [--json]             The current or most recent run.
      report [--profile NAME] [--days N] [--json]
                                  Past runs (kept for 90 days).
      list                        Backups and Google Drive connections.
      add --profile NAME --source PATH --drive REMOTE:FOLDER [--only SUB1,SUB2] [--mirror]
                                  Add a folder pair (creates the backup if needed).
      mode --profile NAME update|mirror [--pair NAME]
                                  Switch a backup's pairs between Update (never deletes
                                  on Drive) and Mirror (files gone from the Mac move to
                                  _Replaced on Drive; more than 1,000 needs a review).
      pause | resume | stop       Control the running backup.
      import-remote NAME [--config FILE] [--as NEWNAME]
                                  Import a Google Drive remote from rclone.conf.
    """

    public static func main(_ arguments: [String]) -> Int32 {
        var args = Array(arguments.dropFirst())
        let command = args.removeFirst()
        func option(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        let json = args.contains("--json")
        do {
            switch command {
            case "help", "--help", "-h":
                print(usage)
                return 0
            case "__worker":
                guard let id = args.first.flatMap(UUID.init) else { return 2 }
                return try RunStore.worker(id) ? 0 : 1
            case "__nightly":
                guard let id = args.first.flatMap(UUID.init) else { return 2 }
                return try RunStore.nightly(id) ? 0 : 1
            case "__retry":
                guard let id = args.first.flatMap(UUID.init) else { return 2 }
                return try RunStore.retryLoop(id) ? 0 : 1
            case "run":
                guard let name = option("--profile") else { fputs(usage + "\n", stderr); return 2 }
                let profile = try ProfileStore.find(name)
                let report = try RunStore.runNow(profile)
                try printReport(report, json: json)
                return report.state == .complete ? 0 : 1
            case "compare":
                guard let name = option("--profile") else { fputs(usage + "\n", stderr); return 2 }
                let profile = try ProfileStore.find(name)
                for pair in profile.pairs {
                    let result = try Engine.compare(pair, profile: profile)
                    let t = result.tallies
                    print("\(pair.displayName): \(pair.source) → \(pair.remote):\(pair.destination)")
                    print("  New:           \(Format.count(t.new.files)) files, \(Format.bytes(t.new.bytes))")
                    print("  Changed:       \(Format.count(t.changed.files)) files, \(Format.bytes(t.changed.bytes))")
                    print("  Same:          \(Format.count(t.same.files)) files")
                    let label = pair.mode == .mirror ? "To remove:    " : "Only on Drive:"
                    print("  \(label) \(Format.count(t.onlyOnDrive.files)) files, \(Format.bytes(t.onlyOnDrive.bytes))")
                    if pair.mode == .mirror, let reason = result.mirrorBlockedReason { print("  Mirror is held back: \(reason)") }
                }
                return 0
            case "status":
                guard let report = RunStore.status() else { print(json ? "null" : "No backups have run yet."); return 0 }
                try printReport(report, json: json)
                return 0
            case "report":
                let days = Double(option("--days") ?? "90") ?? 90
                var reports = RunStore.history().filter { $0.startedAt > Date().addingTimeInterval(-days * 86_400) }
                if let name = option("--profile") {
                    let profile = try ProfileStore.find(name)
                    reports = reports.filter { $0.profileID == profile.id }
                }
                if json {
                    print(String(decoding: try JSON.encoder.encode(reports), as: UTF8.self))
                } else {
                    for report in reports { try printReport(report, json: false); print("") }
                    if reports.isEmpty { print("No reports.") }
                }
                return 0
            case "list":
                for profile in try ProfileStore.all() {
                    let schedule = profile.schedule.enabled ? "nightly at \(profile.schedule.timeText)" : "manual"
                    print("\(profile.name) (\(schedule))")
                    for pair in profile.pairs {
                        print("  \(pair.source) → \(pair.remote):\(pair.destination) [\(pair.mode.label)]")
                    }
                }
                for connection in try Connections.all() { print("Connection: \(connection.name) (\(connection.accessDescription))") }
                return 0
            case "add":
                guard let name = option("--profile"), let source = option("--source"), let drive = option("--drive"),
                      let colon = drive.firstIndex(of: ":") else { fputs(usage + "\n", stderr); return 2 }
                var profile = (try? ProfileStore.find(name)) ?? Profile(name: name)
                let only = option("--only").map { $0.split(separator: ",").map { String($0) } } ?? []
                profile.pairs.append(FolderPair(source: URL(fileURLWithPath: source).standardizedFileURL.path,
                                                remote: String(drive[..<colon]),
                                                destination: String(drive[drive.index(after: colon)...]),
                                                includeSubfolders: only,
                                                mode: args.contains("--mirror") ? .mirror : .update))
                try ProfileStore.save(profile)
                print("Added \(source) → \(drive) to “\(name)”.")
                return 0
            case "mode":
                guard let name = option("--profile"),
                      let mode = args.compactMap({ SyncMode(rawValue: $0.lowercased()) }).first else {
                    fputs(usage + "\n", stderr); return 2
                }
                var profile = try ProfileStore.find(name)
                let only = option("--pair")
                var changed = 0
                for i in profile.pairs.indices where only == nil || profile.pairs[i].displayName == only {
                    profile.pairs[i].mode = mode
                    changed += 1
                }
                guard changed > 0 else { throw fail("“\(name)” has no folder pair called “\(only ?? "")”.") }
                try ProfileStore.save(profile)
                print("\(changed == 1 ? "1 pair uses" : "\(changed) pairs use") \(mode.label) in “\(profile.name)”.")
                return 0
            case "pause": try RunStore.pause(); return 0
            case "resume": try RunStore.resume(); return 0
            case "stop": try RunStore.cancel(); return 0
            case "import-remote":
                guard let name = args.first, !name.hasPrefix("--") else { fputs(usage + "\n", stderr); return 2 }
                let config = option("--config").map { URL(fileURLWithPath: $0) } ?? Connections.defaultRcloneConfig
                try Connections.importRemote(name, from: config, as: option("--as"))
                print("Imported “\(option("--as") ?? name)”.")
                return 0
            default:
                fputs(usage + "\n", stderr)
                return 2
            }
        } catch {
            fputs("drivesync: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    static func printReport(_ report: RunReport, json: Bool) throws {
        if json {
            print(String(decoding: try JSON.encoder.encode(report), as: UTF8.self))
            return
        }
        let date = report.startedAt.formatted(date: .abbreviated, time: .shortened)
        print("\(report.profileName) — \(date) — \(report.headline)")
        for pair in report.pairs {
            var line = "  \(pair.name): \(pair.state.label), \(Format.count(pair.uploadedFiles)) files (\(Format.bytes(pair.uploadedBytes))) uploaded"
            if pair.removedFiles > 0 { line += ", \(pair.removedFiles) moved to _Replaced" }
            if let left = pair.remainingBytes, left > 0, let files = pair.remainingFiles {
                line += ", \(Format.count(files)) files (\(Format.bytes(left))) left"
            }
            print(line)
            if let message = pair.message { print("    \(message)") }
            for error in pair.errors.prefix(5) { print("    • \(error)") }
        }
        if let resume = report.resumeAt {
            print("  Continues at \(resume.formatted(date: .omitted, time: .shortened)).")
        }
    }
}
