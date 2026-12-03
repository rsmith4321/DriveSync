import DriveSyncCore
import SwiftUI

/// The live status of a backup: what it is doing, one progress figure for the whole
/// selection, and the controls for it.
struct LiveProgressCard: View {
    @Environment(AppModel.self) private var model
    let report: RunReport

    var body: some View {
        let progress = report.liveProgress ?? TransferProgress()
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title(progress)).font(.headline)
                Spacer()
                controls
            }
            if report.backupSettingsChanged == true {
                BackupSettingsChangedNotice(report: report)
            }
            if report.state == .quota || progress.googleDriveLimit?.retrying == true {
                GoogleLimitNotice(report: report)
            }
            if report.uploadComparisonComplete == false, report.state.isActive {
                Text("Uploads start once every selected folder has been compared. Files already on Drive are skipped.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if report.state != .quota, let overall = model.backupProgress(report) {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: overall.fraction)
                        .progressViewStyle(.linear)
                        .accessibilityLabel("Backup progress")
                    Text(caption(overall, speed: progress.paused ? 0 : progress.speed))
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            TransferSummaryView(report: report)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }

    private var icon: String {
        switch report.state {
        case .paused, .quota: "pause.circle.fill"
        default: "arrow.triangle.2.circlepath.icloud.fill"
        }
    }

    private var tint: Color { report.state == .running ? .accentColor : .orange }

    private func title(_ progress: TransferProgress) -> String {
        switch report.state {
        case .paused: return progress.pauseReason ?? "Paused"
        case .quota:
            return report.backupSettingsChanged == true ? "Needs a fresh backup" : "Waiting for Google Drive’s upload limit"
        case .pending: return "Starting…"
        default:
            if report.uploadComparisonComplete == false { return "Comparing selected folders…" }
            return "Uploading"
        }
    }

    private func caption(_ overall: BackupProgress, speed: Double) -> String {
        let percent = Int((overall.fraction * 100).rounded(.down))
        var parts = [overall.wholeSelection ? "\(percent)% of the selected folders are on Google Drive"
                                            : "\(percent)% of this backup uploaded"]
        if overall.remaining > 0, speed > 0 {
            let seconds = Double(overall.remaining) / speed
            if seconds < 86_400 {
                parts.append("about \(Format.duration(seconds)) left at this speed")
            } else if let days = Format.daysLeft(remainingBytes: overall.remaining, speed: speed) {
                parts.append("about \(Int(days.rounded(.up))) days left at this speed")
            }
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var controls: some View {
        HStack(spacing: 6) {
            if report.state == .running {
                Button("Pause") { model.pause() }
            } else if report.state == .paused {
                Button("Resume") { model.resume() }
            }
            if report.state != .quota || report.resumeAt != nil {
                Button(report.state == .quota ? "Cancel Retry" : "Stop", role: .destructive) {
                    if report.state == .quota { model.cancelRetry(for: report.profileID) } else { model.stop() }
                }
            }
        }
    }
}

struct LastTransferSummaryCard: View {
    let report: RunReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Last backup · \(report.startedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.headline)
            TransferSummaryView(report: report)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct TransferSummaryView: View {
    let report: RunReport

    var body: some View {
        let summary = report.transferSummary
        let hasPlan = report.uploadComparisonComplete == true || report.state == .complete
        let left = report.uploadComparisonComplete != nil ? report.remainingBytes
            : (report.state == .complete ? 0 : summary.totalBytes.map { max(0, $0 - summary.uploadedBytes) })
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 16)],
                  alignment: .leading, spacing: 12) {
            metric(hasPlan ? "Left to upload" : "Found so far", symbol: "tray.full", tone: .mac,
                   value: left.map(bytes) ?? "—",
                   note: hasPlan ? "Remaining file sizes" : (report.state.isActive ? "Comparing selected folders" : "Comparison incomplete"))
            metric("Uploaded to Drive", symbol: "checkmark.icloud", tone: .drive,
                   value: summary.uploadedBytesIsPartial && summary.uploadedBytes == 0
                       ? "Size unavailable" : bytes(summary.uploadedBytes),
                   note: summary.uploadedBytesIsPartial && summary.uploadedBytes > 0
                       ? "Known file sizes" : uploadedFileCount(report.uploadedFiles) + " completed")
            metric("Speed", symbol: "speedometer", tone: .change,
                   value: summary.lastRate.map { Format.speed($0.bytesPerSecond) } ?? "—",
                   note: summary.lastRate?.measuredAt?.formatted(date: .abbreviated, time: .shortened)
                       ?? (summary.lastRate == nil ? "No sample yet" : "Last recorded"))
        }
        .padding(.vertical, 4)
    }

    private func bytes(_ size: Int64) -> String { size == 0 ? "0 B" : Format.bytes(size) }

    private func metric(_ title: String, symbol: String, tone: IconTone, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol).iconTint(tone).accessibilityHidden(true)
                Text(title).foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct GoogleLimitNotice: View {
    let report: RunReport

    var body: some View {
        let limit = report.googleDriveLimit ?? report.liveProgress?.googleDriveLimit
        let explanation = GoogleLimitExplanation(kind: limit?.kind)
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Label(explanation.title, systemImage: "clock.badge.exclamationmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.orange)
                Text(explanation.summary)
                if report.state == .quota && report.backupSettingsChanged != true {
                    if let next = report.resumeAt {
                        Text("Next ShootCal Backup check \(next.formatted(date: .abbreviated, time: .shortened)).")
                    } else if let message = report.message {
                        Text(message)
                    }
                } else if report.state.isActive && limit?.retrying == true && report.backupSettingsChanged != true {
                    Text("ShootCal Backup is retrying. You can leave this backup running.")
                }
                if let limit {
                    Text("Last reported \(limit.lastSeenAt.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            DisclosureGroup("About this Google Drive limit") {
                VStack(alignment: .leading, spacing: 4) {
                    Text(explanation.detail)
                    Link("Google Drive limits", destination: URL(string: "https://developers.google.com/workspace/drive/api/guides/quotas")!)
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
        .font(.callout)
    }
}

struct BackupSettingsChangedNotice: View {
    @Environment(AppModel.self) private var model
    let report: RunReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Folder settings changed", systemImage: "folder.badge.gearshape")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            if report.state.isActive {
                Text("This backup is using its original folder settings. The saved settings take effect on the next backup.")
            } else {
                Text("The old backup can’t resume with the new settings. Completed files stay on Google Drive. A fresh Update compares again, skips matching files, and uploads changes. Interrupted files may restart.")
                if model.freshUpdateScope(for: report) != nil,
                   model.status?.id == report.id || model.liveReport(for: report.profileID)?.id == report.id {
                    Button("Start Fresh Update") { model.startFreshUpdate(after: report) }
                } else if model.profile(report.profileID) != nil {
                    Button("Review Backup Settings") { model.openProfile(report.profileID) }
                }
            }
        }
        .font(.callout)
    }
}

struct GoogleLimitExplanation {
    let title: String
    let summary: String
    let detail: String

    init(kind: GoogleDriveLimit.Kind?) {
        switch kind {
        case .uploadLimit:
            title = "Google Drive reported an upload limit"
            summary = "Google Workspace allows 750 GB of uploads and copies per user per day across My Drive and shared drives."
            detail = "Uploads and copies from Google Drive for desktop, other apps, and other devices using this account count toward the same limit. Google doesn’t share your exact usage or reset time with ShootCal Backup. The next check shows when ShootCal Backup will try again."
        case .requestRate:
            title = "Google Drive throttled requests"
            summary = "Google temporarily limited how often ShootCal Backup could make requests."
            detail = "Request throttling is separate from the daily limit on upload and copy size. ShootCal Backup waits before retrying. The next check is scheduled by ShootCal Backup."
        case nil:
            title = "Google Drive limited this backup"
            summary = "Google Drive reported a limit for this run."
            detail = "Google may temporarily throttle requests or stop uploads when the daily upload limit is reached. This report records the time ShootCal Backup plans to check again when a retry is scheduled."
        }
    }
}

struct FolderPairRunStatus {
    let state: RunState
    let label: String

    init(pair: PairReport, in report: RunReport) {
        guard report.state == .quota, pair.state == .pending || pair.state == .quota else {
            state = pair.state
            label = pair.state.label
            return
        }

        // Older queued reports saved all unfinished pairs as pending. The
        // interrupted pair kept the engine's limit event or its progress.
        let interrupted = report.pairs.first(where: { $0.state == .quota })
            ?? report.googleDriveLimit.flatMap { limit in
                report.pairs.first {
                    $0.state == .pending && $0.progress?.googleDriveLimit?.lastSeenAt == limit.lastSeenAt
                }
            }
            ?? report.pairs.last(where: {
                $0.state == .pending && ($0.progress != nil || $0.message != nil)
            })
        if interrupted?.id == pair.id {
            state = .quota
            label = "Waiting for Google Drive"
        } else {
            state = .pending
            label = report.resumeAt == nil ? "Not started" : "Queued"
        }
    }
}

func uploadedFileCount(_ count: Int64) -> String {
    "\(Format.count(count)) \(count == 1 ? "file" : "files")"
}

func uploadedFileSummary(_ count: Int64, bytes: Int64) -> String {
    let files = uploadedFileCount(count)
    return bytes > 0 ? "\(files) · \(Format.bytes(bytes))" : files
}

func symbol(_ state: RunState) -> String {
    switch state {
    case .complete: "checkmark.circle.fill"
    case .running: "arrow.up.circle.fill"
    case .pending: "circle.dotted"
    case .paused, .quota: "pause.circle.fill"
    case .timeLimit: "clock.badge.exclamationmark"
    case .cancelled: "stop.circle"
    case .failed: "exclamationmark.triangle.fill"
    }
}

func color(_ state: RunState) -> Color {
    switch state {
    case .complete: .green
    case .running: .accentColor
    case .failed: .red
    case .paused, .quota, .timeLimit: .orange
    default: .secondary
    }
}

extension RunReport {
    /// A short outcome for lists and titles. The full explanation is `displayMessage`.
    var outcomeTitle: String {
        switch state {
        case .complete: "Backup complete"
        case .pending: "Starting"
        case .running: "Uploading"
        case .paused: "Paused"
        case .quota: resumeAt == nil ? "Stopped at Google’s upload limit" : "Waiting for Google’s upload limit"
        case .timeLimit: "Stopped at the time limit"
        case .cancelled: "Stopped"
        case .failed: "Didn’t finish"
        }
    }

    var displayMessage: String? {
        let text = message ?? pairs.compactMap(\.message).first
        guard let text, text != "Stopped." else { return nil }
        // Reports saved before 0.3.6 guessed at a restart.
        if text.hasPrefix("The backup stopped unexpectedly") {
            return "The backup stopped before it finished. Choose Back Up Now to continue; files already on Drive won’t upload again."
        }
        return text
    }
}
