import DriveSyncCore
import SwiftUI

struct FolderActivityDashboard: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    private var inventory: FolderSizeInventory? { model.folderSizeInventory(for: profile.id) }

    @State private var showFolders = true

    var body: some View {
        let live = model.liveReport(for: profile.id)
        let finished = model.lastFinishedReport(for: profile.id)
        VStack(alignment: .leading, spacing: 14) {
            recentTransfers(live: live, finished: finished)
            Divider()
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

    private func recentTransfers(live: RunReport?, finished: RunReport?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let active = live?.pairs
                .filter { $0.state == .running }
                .flatMap { pair in pair.currentUploads.map { (pair: pair, file: $0) } } ?? []
            if !active.isEmpty {
                transferHeading("Uploading now", symbol: "arrow.up.circle.fill", tone: .mac)
                ForEach(Array(active.prefix(5).enumerated()), id: \.offset) { _, item in
                    HStack {
                        transferName(item.file.name, pair: item.pair.name)
                        Spacer()
                        if item.file.size > 0 {
                            Text(byteLabel(item.file.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout)
                }
                if active.count > 5 {
                    Text("\(active.count - 5) more active").font(.caption).foregroundStyle(.secondary)
                }
            }

            transferHeading("Recently uploaded", symbol: "checkmark.circle.fill", tone: .drive)
            let recent = recentUploads(live: live, finished: finished)
            if recent.isEmpty {
                Text("No completed uploads recorded yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(recent.prefix(5)) { upload in
                    HStack {
                        transferName(upload.relativePath, pair: profile.pairs.first { $0.id == upload.pairID }?.displayName)
                        Spacer()
                        if let size = upload.size {
                            Text(byteLabel(size)).monospacedDigit()
                        }
                        if let date = upload.completedAt {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func transferHeading(_ title: String, symbol: String, tone: IconTone) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).iconTint(tone)
        }
        .font(.subheadline.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
    }

    private func recentUploads(live: RunReport?, finished: RunReport?) -> [RecentUpload] {
        let prior = [finished].compactMap { $0 }
            + model.history.filter { $0.profileID == profile.id }
        let recent = (live?.recentUploads ?? []) + prior.flatMap(\.recentUploads)
        var seen = Set<UUID>()
        return Array(recent.filter { seen.insert($0.id).inserted }.prefix(5))
    }

    private func transferName(_ path: String, pair: String?) -> some View {
        let label = if profile.pairs.count > 1, let pair { "\(pair) · \(path)" } else { path }
        return Text(label).lineLimit(1).truncationMode(.middle).help(label)
    }
}

