import DriveSyncCore
import SwiftUI

struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: UUID?

    var body: some View {
        HSplitView {
            List(model.history, selection: $selected) { report in
                HStack(alignment: .top) {
                    Image(systemName: symbol(report.state)).foregroundStyle(color(report.state))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(report.outcomeTitle).fontWeight(.medium)
                        Text("\(report.profileName) · \(report.startedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                        if report.uploadedFiles > 0 {
                            Text("Uploaded \(uploadedFileSummary(report.uploadedFiles, bytes: report.uploadedBytes))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .tag(report.id)
            }
            .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)

            Group {
                if let report = model.history.first(where: { $0.id == selected }) ?? model.history.first {
                    ScrollView { ReportDetail(report: report).padding(20) }
                } else {
                    ContentUnavailableView("No backups yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Each backup is listed here when it ends. ShootCal Backup keeps 90 days."))
                }
            }
            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("History")
    }
}

struct ReportDetail: View {
    let report: RunReport

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: report.state == .complete ? "checkmark.seal.fill" : symbol(report.state))
                    .font(.system(size: 34))
                    .foregroundStyle(color(report.state))
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.outcomeTitle).font(.title2.weight(.semibold))
                    Text(subtitle).foregroundStyle(.secondary)
                }
            }
            if let message = report.displayMessage, report.state != .complete {
                Text(message).font(.callout).textSelection(.enabled)
            }

            TransferSummaryView(report: report)
            if let left = report.remainingBytes, left > 0 {
                HStack(spacing: 24) {
                    figure(report.uploadComparisonComplete == false ? "Found so far" : "Left to upload", uploadedFileSummary(report.remainingFiles ?? 0, bytes: left))
                    if report.uploadComparisonComplete != false, let days = Format.daysLeft(remainingBytes: left, speed: 0), days >= 1 {
                        figure("At 750 GB/day", "about \(Int(days.rounded(.up))) days")
                            .help("This estimate assumes the full Google Workspace daily upload allowance is available. Uploads and copies from other apps can extend it.")
                    }
                }
            }
            if report.backupSettingsChanged == true {
                BackupSettingsChangedNotice(report: report)
            }
            if report.googleDriveLimit != nil || report.state == .quota {
                GoogleLimitNotice(report: report)
            }

            VStack(alignment: .leading, spacing: 10) {
                ForEach(report.pairs) { pair in
                    let status = FolderPairRunStatus(pair: pair, in: report)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: symbol(status.state)).foregroundStyle(color(status.state))
                            Text(pair.name).fontWeight(.medium)
                            if let mode = pair.mode {
                                Text(mode.label)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: Capsule())
                            }
                            Text(pair.destination).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if report.state == .quota { Text(status.label).foregroundStyle(.secondary) }
                            Text(uploadedFileSummary(pair.uploadedFiles, bytes: pair.uploadedBytes))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        if pair.removedFiles > 0 {
                            Text("\(Format.count(pair.removedFiles)) files gone from the Mac moved to \(PairRules.reserved) in Drive").font(.callout)
                        }
                        if report.pairs.count > 1, let left = pair.remainingBytes, left > 0 {
                            let label = report.uploadComparisonComplete == false ? "Found so far" : "Still to upload"
                            Text("\(label): \(Format.count(pair.remainingFiles ?? 0)) files (\(Format.bytes(left)))").font(.callout)
                        }
                        if let message = pair.message, message != report.message, message != "Stopped." {
                            Text(message).font(.callout).foregroundStyle(pair.state == .complete ? Color.secondary : Color.orange)
                        }
                        let interrupted = pair.errors.filter { $0.localizedCaseInsensitiveContains("context canceled") }
                        let problems = pair.errors.filter { !$0.localizedCaseInsensitiveContains("context canceled") }
                        if !interrupted.isEmpty {
                            Text("\(interrupted.count) \(interrupted.count == 1 ? "file was" : "files were") interrupted mid-upload and will upload again next time.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if !problems.isEmpty {
                            DisclosureGroup("\(problems.count) \(problems.count == 1 ? "message" : "messages") from the upload") {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(problems, id: \.self) { error in
                                        Text(error).font(.caption).foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                            }
                            .font(.callout)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subtitle: String {
        var parts = [report.profileName, report.startedAt.formatted(date: .complete, time: .shortened)]
        if let end = report.finishedAt { parts.append("took \(Format.duration(end.timeIntervalSince(report.startedAt)))") }
        switch report.trigger {
        case .scheduled: parts.append("nightly")
        case .commandLine: parts.append("started by a script")
        case .retry: parts.append("continued after Google's limit")
        case .manual: break
        }
        if report.mode == .mirror || report.pairs.contains(where: { $0.mode == .mirror }) { parts.append("Mirror") }
        return parts.joined(separator: " · ")
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3).monospacedDigit()
        }
    }
}
