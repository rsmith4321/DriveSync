import Foundation

struct Job: Codable {
    var profile: Profile
    var mode: SyncMode
    /// Pair ID → digest of the removal list the person approved (Mirror only).
    var approvals: [String: String]
    var report: RunReport
}

private struct ControlFile: Codable {
    var runID: UUID
    var action: String // "pause" or "cancel"
}

/// Runs backups. Every run happens in a background process (this same executable with
/// a hidden command), so closing the app never stops an upload. One run at a time.
public enum RunStore {
    static let runLock = "run.lock"
    static let historyDays = 90
    static let quotaRetryDelay: TimeInterval = 2 * 3600

    static var activeURL: URL { get throws { try Paths.directory("runtime").appendingPathComponent("active.json") } }
    static var controlURL: URL { get throws { try Paths.directory("runtime").appendingPathComponent("control.json") } }
    static func jobURL(_ id: UUID) throws -> URL { try Paths.directory("runtime").appendingPathComponent("job-\(id.uuidString).json") }
    static func retryURL(_ profile: UUID) throws -> URL { try Paths.directory("retries").appendingPathComponent("\(profile.uuidString).json") }
    static func historyURL(_ id: UUID) throws -> URL { try Paths.directory("history").appendingPathComponent("\(id.uuidString).json") }
    static func cursorURL(_ profile: UUID) throws -> URL { try Paths.directory("scheduled").appendingPathComponent("\(profile.uuidString).json") }

    // MARK: Status

    /// The current or most recent run. Repairs a run whose process ended without saying so.
    public static func status() -> RunReport? {
        guard var report = (try? JSON.read(RunReport.self, at: activeURL)) ?? nil else { return nil }
        if report.state.isActive, !FileLock.isHeld(runLock) {
            if report.state == .pending, Date().timeIntervalSince(report.startedAt) < 30 { return report }
            report.state = .failed
            report.message = "The backup stopped unexpectedly (the Mac may have restarted). Run it again to continue."
            for i in report.pairs.indices where report.pairs[i].state.isActive {
                report.pairs[i].state = .failed
            }
            try? finish(&report)
        }
        if report.state == .quota, let retry = try? JSON.read(Job.self, at: retryURL(report.profileID)),
           retry.report.id == report.id {
            report.resumeAt = retry.report.resumeAt
        }
        return report
    }

    public static var isRunning: Bool { FileLock.isHeld(runLock) }

    public static func history(profile: UUID? = nil) -> [RunReport] {
        guard let dir = try? Paths.directory("history"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? JSON.read(RunReport.self, at: $0)) ?? nil }
            .filter { profile == nil || $0.profileID == profile }
            .sorted { $0.startedAt > $1.startedAt }
    }

    // MARK: Start and control

    /// Starts a backup in the background and returns right away.
    public static func start(_ profile: Profile, mode: SyncMode = .update, onlyPair: UUID? = nil,
                             approvals: [UUID: String] = [:]) throws {
        var lock = try FileLock.tryAcquire(runLock)
        guard lock != nil else { throw fail("A backup is already running.") }
        var profile = profile
        if let onlyPair { profile.pairs.removeAll { $0.id != onlyPair } }
        let job = try makeJob(profile, mode: mode, trigger: .manual, approvals: approvals)
        try JSON.write(job, to: jobURL(job.report.id))
        try JSON.write(job.report, to: activeURL)
        JSON.remove(try controlURL)
        lock = nil // release it so the worker can take it
        try Spawn.detached(["__worker", job.report.id.uuidString])
    }

    static func makeJob(_ profile: Profile, mode: SyncMode, trigger: RunTrigger, approvals: [UUID: String]) throws -> Job {
        guard !profile.pairs.isEmpty else { throw fail("Add a folder pair first.") }
        if mode == .mirror {
            for pair in profile.pairs where approvals[pair.id] == nil {
                throw fail("Compare “\(pair.displayName)” and review what Mirror removes before running it.")
            }
        }
        let pairs = profile.pairs.map {
            PairReport(id: $0.id, name: $0.displayName, source: $0.source, destination: "\($0.remote):\($0.destination)",
                       mode: mode == .mirror ? .mirror : $0.mode)
        }
        let report = RunReport(id: UUID(), profileID: profile.id, profileName: profile.name, mode: mode, trigger: trigger,
                               startedAt: Date(), finishedAt: nil, state: .pending, message: nil, resumeAt: nil, pairs: pairs)
        return Job(profile: profile, mode: mode,
                   approvals: Dictionary(uniqueKeysWithValues: approvals.map { ($0.key.uuidString, $0.value) }), report: report)
    }

    public static func pause() throws {
        guard let report = status(), report.state == .running || report.state == .paused else {
            throw fail("Nothing is uploading right now.")
        }
        try JSON.write(ControlFile(runID: report.id, action: "pause"), to: controlURL)
    }

    public static func resume() throws {
        JSON.remove(try controlURL)
    }

    /// Stops the running backup, or cancels a retry that is waiting for Google's limit.
    public static func cancel() throws {
        guard var report = status() else { throw fail("Nothing to stop.") }
        if report.state == .quota {
            JSON.remove(try retryURL(report.profileID))
            report.state = .cancelled
            report.resumeAt = nil
            report.message = "The waiting retry was cancelled."
            try finish(&report)
            return
        }
        guard report.state.isActive else { throw fail("Nothing to stop.") }
        try JSON.write(ControlFile(runID: report.id, action: "cancel"), to: controlURL)
    }

    // MARK: Background entry points

    /// `__worker <job>`: runs a backup the app started.
    static func worker(_ id: UUID) throws -> Bool {
        let url = try jobURL(id)
        guard let job = try JSON.read(Job.self, at: url) else { throw fail("That backup is no longer waiting to start.") }
        JSON.remove(url)
        guard let lock = try FileLock.tryAcquire(runLock) else {
            var report = job.report
            report.state = .failed
            report.message = "Another backup was already running."
            try finish(&report)
            return false
        }
        return try execute(job, lock: lock)
    }

    /// `run --profile`: runs a backup in this process and waits (for scripts, e.g. after FreeFileSync).
    public static func runNow(_ profile: Profile, trigger: RunTrigger = .commandLine) throws -> RunReport {
        guard let lock = try FileLock.tryAcquire(runLock) else { throw fail("A backup is already running.") }
        let job = try makeJob(profile, mode: .update, trigger: trigger, approvals: [:])
        _ = try execute(job, lock: lock)
        return (try? JSON.read(RunReport.self, at: historyURL(job.report.id))) ?? job.report
    }

    /// `__nightly <profile>`: launchd calls this at the scheduled time and every 5 minutes,
    /// so a night missed while the Mac slept runs when it wakes.
    static func nightly(_ profileID: UUID) throws -> Bool {
        if try runRetryIfDue(profileID) { return true }
        guard let profile = try ProfileStore.load(profileID), profile.schedule.enabled else { return true }
        let due = lastDueDate(profile.schedule, now: Date())
        if let last = try JSON.read(Date.self, at: cursorURL(profileID)), last >= due { return true }
        guard let lock = try FileLock.tryAcquire(runLock) else { return false }
        try JSON.write(due, to: cursorURL(profileID))
        let job = try makeJob(profile, mode: .update, trigger: .scheduled, approvals: [:])
        return try execute(job, lock: lock)
    }

    /// `__retry <profile>`: waits for Google's upload limit to clear, then continues.
    static func retryLoop(_ profileID: UUID) throws -> Bool {
        guard let first = try JSON.read(Job.self, at: retryURL(profileID)) else { return false }
        while true {
            guard let job = try JSON.read(Job.self, at: retryURL(profileID)), job.report.id == first.report.id,
                  job.report.resumeAt == first.report.resumeAt else { return false }
            if try runRetryIfDue(profileID) { return true }
            Thread.sleep(forTimeInterval: 60)
        }
    }

    static func runRetryIfDue(_ profileID: UUID) throws -> Bool {
        guard var job = try JSON.read(Job.self, at: retryURL(profileID)) else { return false }
        if let resume = job.report.resumeAt, resume > Date() { return false }
        guard let lock = try FileLock.tryAcquire(runLock) else { return false }
        JSON.remove(try retryURL(profileID))
        guard let current = try ProfileStore.load(profileID), current.pairs == job.profile.pairs else {
            job.report.state = .cancelled
            job.report.resumeAt = nil
            job.report.message = "The waiting retry was cancelled because the folder pairs changed."
            try finish(&job.report)
            return true
        }
        job.profile = current
        job.report.trigger = .retry
        _ = try execute(job, lock: lock)
        return true
    }

    static func lastDueDate(_ schedule: Schedule, now: Date) -> Date {
        let calendar = Calendar.current
        let today = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: now) ?? now
        return today <= now ? today : calendar.date(byAdding: .day, value: -1, to: today) ?? today
    }

    // MARK: The run itself

    private static func control(for job: Job) -> () -> RunControl {
        let unattended = job.report.trigger != .manual
        let schedule = job.profile.schedule
        let url = try? controlURL
        let runID = job.report.id
        return {
            if let url, let file = try? JSON.read(ControlFile.self, at: url), file.runID == runID {
                return file.action == "cancel" ? .cancel : .pause("Paused")
            }
            if unattended && schedule.pauseOnBattery && Power.onBattery { return .pause("Paused while on battery power") }
            if unattended && schedule.pauseWhenBusy && Power.busy { return .pause("Paused while the Mac is busy or hot") }
            return .run
        }
    }

    static func execute(_ input: Job, lock: FileLock) throws -> Bool {
        var job = input
        let control = control(for: job)
        let unattended = job.report.trigger != .manual
        let deadline = unattended ? job.profile.schedule.windowHours.map { Date().addingTimeInterval($0 * 3600) } : nil
        let sleep = SleepAssertion(job.profile.schedule.preventSleep)
        defer { _ = sleep; _ = lock }
        job.report.state = .running
        job.report.message = nil
        job.report.resumeAt = nil
        job.report.finishedAt = nil
        try JSON.write(job.report, to: activeURL)

        var lastSave = Date.distantPast
        for (index, pair) in job.profile.pairs.enumerated() {
            guard index < job.report.pairs.count else { break }
            if job.report.pairs[index].state == .complete { continue }
            if control() == .cancel {
                job.report.state = .cancelled
                job.report.message = "Stopped."
                break
            }
            if let deadline, deadline <= Date() {
                job.report.state = .timeLimit
                job.report.message = "The time limit was reached before every folder pair finished."
                break
            }
            job.report.pairs[index].state = .running
            job.report.pairs[index].message = nil
            job.report.pairs[index].remainingBytes = nil
            job.report.pairs[index].remainingFiles = nil
            try? JSON.write(job.report, to: activeURL)
            let baseFiles = job.report.pairs[index].uploadedFiles
            let baseBytes = job.report.pairs[index].uploadedBytes
            let outcome: PairOutcome
            do {
                outcome = try Engine.run(pair, profile: job.profile, mode: job.mode == .mirror ? .mirror : pair.mode,
                                         approvedDigest: job.approvals[pair.id.uuidString], deadline: deadline,
                                         control: control) { progress in
                    job.report.pairs[index].progress = progress
                    let state: RunState = progress.paused ? .paused : .running
                    job.report.pairs[index].state = state
                    job.report.state = state
                    if Date().timeIntervalSince(lastSave) >= 0.5 {
                        lastSave = Date()
                        try? JSON.write(job.report, to: activeURL)
                    }
                }
            } catch {
                outcome = PairOutcome(state: .failed, message: error.localizedDescription, progress: TransferProgress())
            }
            var item = job.report.pairs[index]
            item.state = outcome.state
            item.message = outcome.message
            item.progress = outcome.progress
            item.uploadedFiles = baseFiles + outcome.uploadedFiles
            item.uploadedBytes = baseBytes + outcome.uploadedBytes
            item.removedFiles += outcome.removedFiles
            item.errors = Array((item.errors + outcome.errors).suffix(50))
            if outcome.state == .complete { item.remainingFiles = 0; item.remainingBytes = 0 }
            job.report.pairs[index] = item
            job.report.state = .running
            try? JSON.write(job.report, to: activeURL)
            if [.cancelled, .quota, .timeLimit].contains(outcome.state) {
                job.report.state = outcome.state
                job.report.message = outcome.message
                break
            }
        }
        if job.report.state == .running || job.report.state == .paused {
            if job.report.pairs.allSatisfy({ $0.state == .complete }) {
                job.report.state = .complete
                job.report.message = nil
            } else {
                job.report.state = .failed
                job.report.message = job.report.pairs.compactMap(\.message).first ?? "One or more folder pairs need a look."
            }
        }

        // For the morning report: what is still waiting after a run that stopped early.
        if [.timeLimit, .quota].contains(job.report.state) {
            for (index, pair) in job.profile.pairs.enumerated() where job.report.pairs[index].state != .complete {
                if let tally = try? Engine.remaining(pair, profile: job.profile, control: { .run }) {
                    job.report.pairs[index].remainingFiles = tally.files
                    job.report.pairs[index].remainingBytes = tally.bytes
                }
            }
        }

        if job.report.state == .quota {
            if job.approvals.isEmpty {
                job.report.resumeAt = Date().addingTimeInterval(quotaRetryDelay)
                job.report.message = "Google's daily upload limit (750 GB) was reached. DriveSync continues by itself."
                for i in job.report.pairs.indices where job.report.pairs[i].state != .complete {
                    job.report.pairs[i].state = .pending
                }
                job.report.state = .quota
                try JSON.write(job, to: retryURL(job.profile.id))
                try JSON.write(job.report, to: activeURL)
                try? JSON.write(job.report, to: historyURL(job.report.id))
                JSON.remove(try controlURL)
                if job.report.trigger == .manual || !job.profile.schedule.enabled {
                    try? Spawn.detached(["__retry", job.profile.id.uuidString])
                }
                return false
            }
            job.report.message = "Google's daily upload limit was reached. Compare again and rerun Mirror tomorrow."
        }
        try finish(&job.report)
        JSON.remove(try controlURL)
        if job.profile.notify {
            Notifier.post(title: job.report.profileName, body: summary(job.report))
        }
        return job.report.state == .complete
    }

    static func finish(_ report: inout RunReport) throws {
        report.finishedAt = Date()
        try JSON.write(report, to: historyURL(report.id))
        try JSON.write(report, to: activeURL)
        let cutoff = Date().addingTimeInterval(-Double(historyDays) * 86_400)
        for old in history() where old.startedAt < cutoff {
            JSON.remove(try historyURL(old.id))
        }
    }

    public static func summary(_ report: RunReport) -> String {
        var parts = [report.headline]
        if report.uploadedFiles > 0 {
            parts.append("Uploaded \(Format.count(report.uploadedFiles)) files (\(Format.bytes(report.uploadedBytes))).")
        }
        if let left = report.remainingBytes, left > 0 {
            parts.append("\(Format.bytes(left)) still to upload.")
        }
        return parts.joined(separator: " ")
    }
}
