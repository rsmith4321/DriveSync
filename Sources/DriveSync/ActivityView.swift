import DriveSyncCore
import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let report = model.status, report.state.isActive || report.state == .quota {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        LiveProgressCard(report: report, compact: false)
                        PairStatusList(report: report)
                    }
                    .padding(20)
                }
            } else if let report = model.status {
                ScrollView {
                    ReportDetail(report: report).padding(20)
                }
            } else {
                ContentUnavailableView("Nothing is uploading", systemImage: "icloud",
                                       description: Text("Start a backup with Update, or turn on a nightly schedule."))
            }
        }
        .navigationTitle("Activity")
    }
}

struct LiveProgressCard: View {
    @Environment(AppModel.self) private var model
    let report: RunReport
    let compact: Bool

    var body: some View {
        let progress = report.liveProgress ?? TransferProgress()
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title(progress)).font(compact ? .headline : .title3.weight(.semibold))
                Spacer()
                controls
            }
            if report.state == .quota || progress.googleDriveLimit?.retrying == true {
                GoogleLimitNotice(report: report)
            }
            if report.state != .quota {
                ProgressView(value: progress.fraction ?? 0)
                    .progressViewStyle(.linear)
                HStack(spacing: 18) {
                    stat("Uploaded", "\(Format.bytes(progress.bytes)) of \(Format.bytes(progress.totalBytes))")
                    stat("Files", "\(Format.count(progress.transfers)) of \(Format.count(progress.totalTransfers))")
                    stat("Speed", progress.paused ? "—" : Format.speed(progress.speed))
                    stat("Time left", eta(progress))
                    if let days = daysLeft(progress), days >= 1 {
                        stat("At 750 GB a day", "about \(Int(days.rounded(.up))) days")
                    }
                    if !compact { stat("Checked", Format.count(progress.checks)) }
                }
                if !compact && !progress.current.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Uploading now").font(.subheadline.weight(.semibold))
                        ForEach(progress.current, id: \.name) { file in
                            HStack {
                                Text(file.name).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(Format.bytes(file.size)).foregroundStyle(.secondary).monospacedDigit()
                                ProgressView(value: Double(file.percentage), total: 100).frame(width: 120)
                            }
                            .font(.callout)
                        }
                    }
                    .padding(.top, 4)
                }
            }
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
        case .paused: return "\(report.profileName): \(progress.pauseReason ?? "Paused")"
        case .quota: return "\(report.profileName) is waiting for Google Drive"
        case .pending: return "\(report.profileName): starting…"
        default:
            if let pair = report.pairs.first(where: { $0.state == .running }) {
                if progress.totalTransfers == 0 && progress.checks == 0 { return "\(pair.name): checking what changed…" }
                return "\(pair.name): uploading"
            }
            return "\(report.profileName): uploading"
        }
    }

    private func eta(_ p: TransferProgress) -> String {
        guard let eta = p.eta, eta > 0, !p.paused else { return "—" }
        return Format.duration(eta)
    }

    private func daysLeft(_ p: TransferProgress) -> Double? {
        let remaining = p.totalBytes - p.bytes
        guard remaining > googleDailyUploadLimit / 2 else { return nil }
        return Format.daysLeft(remainingBytes: remaining, speed: p.speed)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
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
        .controlSize(compact ? .small : .regular)
    }
}

struct GoogleLimitNotice: View {
    let report: RunReport

    var body: some View {
        let limit = report.googleDriveLimit ?? report.liveProgress?.googleDriveLimit
        VStack(alignment: .leading, spacing: 4) {
            Label(label(limit), systemImage: "clock.badge.exclamationmark")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            if report.state == .quota {
                if let next = report.resumeAt {
                    Text("DriveSync will try again \(next.formatted(date: .abbreviated, time: .shortened)).")
                } else if let message = report.message {
                    Text(message)
                }
            } else if report.state.isActive && limit?.retrying == true {
                Text("DriveSync is retrying the request. You can leave this backup running.")
            }
            if let limit {
                Text("Last reported \(limit.lastSeenAt.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func label(_ limit: GoogleDriveLimit?) -> String {
        switch limit?.kind {
        case .uploadLimit: "Google Drive reported an upload limit"
        case .requestRate: "Google Drive throttled requests"
        case nil: "Google Drive limited this backup"
        }
    }
}

struct PairStatusList: View {
    let report: RunReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Folder pairs").font(.headline)
            ForEach(report.pairs) { pair in
                HStack {
                    Image(systemName: symbol(pair.state)).foregroundStyle(color(pair.state))
                    VStack(alignment: .leading) {
                        Text(pair.name)
                        Text(pair.destination).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(pair.state.label).foregroundStyle(.secondary)
                    if pair.uploadedFiles > 0 {
                        Text("\(Format.count(pair.uploadedFiles)) files · \(Format.bytes(pair.uploadedBytes))")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }
        }
    }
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
