import DriveSyncCore
import SwiftUI

struct FolderActivityDashboard: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    private var inventory: FolderSizeInventory? { model.folderSizeInventory(for: profile.id) }

    @State private var showFolders = true
    @State private var showAllUploads = false

    var body: some View {
        let live = model.liveReport(for: profile.id)
        let active = live?.pairs
            .filter { $0.state == .running }
            .flatMap { pair in pair.currentUploads.map { (pair: pair, file: $0) } }
            // The file with the most left to send leads, rather than one that is just finishing.
            .sorted { ($0.file.size - $0.file.bytes) > ($1.file.size - $1.file.bytes) } ?? []
        let finished = recentUploads(live: live, finished: model.lastFinishedReport(for: profile.id))
        VStack(alignment: .leading, spacing: 14) {
            if !active.isEmpty || !finished.isEmpty {
                uploads(active, finished: finished)
                Divider()
            }
            DisclosureGroup(isExpanded: $showFolders) {
                VStack(alignment: .leading, spacing: 8) {
                    if inventory?.isRefreshing == true {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(inventory?.progressMessage ?? "Measuring folder sizes…")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                    }
                    if let error = inventory?.error {
                        Label {
                            Text(error).textSelection(.enabled)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle").iconTint(.warning)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    FolderTreeView(profile: profile)
                }
                .padding(.top, 8)
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Folders").font(.headline)
                    Text(folderSummary).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    sizeActions
                }
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .task(id: profile.pairs) {
            model.measureLocalSizeIfNeeded(for: profile)
        }
        .task(id: "\(inventory?.localMeasuredAt?.timeIntervalSince1970 ?? 0) \(inventory?.isRefreshing == true)") {
            // After the Mac side, measure Drive so the two columns line up.
            model.measureDriveIfNeeded(for: profile)
        }
    }

    private var folderSummary: String {
        guard let bytes = model.selectedLocalBytes(for: profile) else {
            return inventory?.isRefreshing == true ? "Measuring…" : ""
        }
        return "\(byteLabel(bytes)) selected on this Mac"
    }

    private func byteLabel(_ bytes: Int64) -> String { bytes == 0 ? "0 B" : Format.bytes(bytes) }

    @ViewBuilder
    private var sizeActions: some View {
        if inventory?.isRefreshing == true {
            Button("Cancel Size Refresh") { model.cancelFolderSizes(for: profile.id) }
                .controlSize(.small)
        } else {
            Button("Refresh Sizes") { model.refreshFolderSizes(for: profile) }
                .controlSize(.small)
                .help("Measure every selected folder on this Mac and on Google Drive. Large backups take a few minutes.")
        }
    }

    /// One list: the file uploading now (others uploading alongside it behind "more"), then the
    /// files that just finished, ticked.
    private func uploads(_ active: [(pair: PairReport, file: CurrentFile)], finished: [RecentUpload]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let first = active.first {
                HStack(spacing: 8) {
                    uploadIcon("arrow.up.circle.fill", tone: .mac, label: "Uploading")
                    uploadRow(first)
                    if active.count > 1 {
                        Button {
                            withAnimation(.snappy) { showAllUploads.toggle() }
                        } label: {
                            HStack(spacing: 3) {
                                Text(showAllUploads ? "Show less" : "\(active.count - 1) more")
                                Image(systemName: "chevron.down")
                                    .rotationEffect(.degrees(showAllUploads ? 180 : 0))
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .help(showAllUploads ? "Show one upload" : "Show every file uploading now")
                    }
                }
                if showAllUploads {
                    ForEach(Array(active.dropFirst().enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            uploadIcon("arrow.up.circle", tone: .mac, label: "Uploading")
                            uploadRow(item)
                        }
                    }
                    .transition(.opacity)
                }
            }
            ForEach(finished.prefix(active.isEmpty ? 5 : 4)) { upload in
                HStack(spacing: 8) {
                    uploadIcon("checkmark.circle.fill", tone: .drive, label: "Uploaded")
                    transferName(upload.relativePath, pair: profile.pairs.first { $0.id == upload.pairID }?.displayName)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Group {
                        if let size = upload.size { Text(byteLabel(size)) }
                        if let date = upload.completedAt {
                            Text(date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,
                                                time: .shortened))
                        }
                    }
                    .monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
    }

    private func uploadIcon(_ symbol: String, tone: IconTone, label: String) -> some View {
        Image(systemName: symbol).iconTint(tone).frame(width: 16).accessibilityLabel(label)
    }

    private func recentUploads(live: RunReport?, finished: RunReport?) -> [RecentUpload] {
        let prior = [finished].compactMap { $0 }
            + model.history.filter { $0.profileID == profile.id }
        let recent = (live?.recentUploads ?? []) + prior.flatMap(\.recentUploads)
        var seen = Set<UUID>()
        return Array(recent.filter { seen.insert($0.id).inserted }.prefix(5))
    }

    private func uploadRow(_ item: (pair: PairReport, file: CurrentFile)) -> some View {
        HStack {
            transferName(item.file.name, pair: item.pair.name)
            Spacer()
            if item.file.size > 0 {
                // Small files go up in one piece and then wait for Google to confirm them.
                Text(item.file.percentage >= 100 ? "Confirming · \(byteLabel(item.file.size))"
                                                 : "\(item.file.percentage)% of \(byteLabel(item.file.size))")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .help(item.file.percentage >= 100 ? "Sent; waiting for Google Drive to confirm the upload." : "")
            }
        }
    }

    private func transferName(_ path: String, pair: String?) -> some View {
        let label = if profile.pairs.count > 1, let pair { "\(pair) · \(path)" } else { path }
        return Text(label).lineLimit(1).truncationMode(.middle).help(label)
    }
}

