import DriveSyncCore
import SwiftUI

struct FolderActivityDashboard: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    private var inventory: FolderSizeInventory? { model.folderSizeInventory(for: profile.id) }

    @State private var showFolders = false

    var body: some View {
        let live = model.liveReport(for: profile.id)
        let finished = model.lastFinishedReport(for: profile.id)
        let report = live ?? finished
        VStack(alignment: .leading, spacing: 14) {
            recentTransfers(live: live, finished: finished)
            Divider()
            DisclosureGroup(isExpanded: $showFolders) {
                VStack(alignment: .leading, spacing: 10) {
                    sizeStatus
                    folderColumns(live: live, report: report)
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
            model.loadFolderNames(for: profile)
            model.measureLocalSizeIfNeeded(for: profile)
        }
    }

    private var folderSummary: String {
        let count = profile.pairs.reduce(0) { total, pair in
            total + (pair.includeSubfolders.isEmpty ? max(1, model.topLevelFolders(for: pair.id).count) : pair.includeSubfolders.count)
        }
        var text = "\(count) \(count == 1 ? "folder" : "folders")"
        if let bytes = inventory?.selectedLocalBytes {
            text += " · \(byteLabel(bytes)) on this Mac"
        } else if inventory?.isRefreshing == true {
            text += " · measuring…"
        }
        return text
    }

    private var showsDriveSizes: Bool {
        inventory?.rows.values.contains { $0.values.contains { $0.driveBytes != nil } } ?? false
    }

    private func folderColumns(live: RunReport?, report: RunReport?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FolderActivityColumns {
                columnHeading("On this Mac", symbol: "folder.fill", tone: .mac)
                columnHeading("On Google Drive", symbol: "icloud.fill", tone: .drive)
                if showsDriveSizes {
                    Text("Size on Drive").frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)

            ForEach(profile.pairs) { pair in
                let pairReport = report?.pairs.first {
                    $0.id == pair.id && $0.source == pair.source && $0.destination == "\(pair.remote):\(pair.destination)"
                }
                let sizes = inventory?.rows[pair.id] ?? [:]
                let activity = Dictionary(uniqueKeysWithValues: (pairReport?.folderActivity ?? []).map { ($0.folder, $0) })
                let localFolders = Set(model.topLevelFolders(for: pair.id))
                let macMeasured = sizes.values.contains { $0.localBytes != nil }
                ForEach(groups(for: pair, observed: activity.keys, measured: sizes.keys, localFolders: localFolders), id: \.self) { path in
                    let folderSizes = sizes[path]
                    let driveOnly = !path.isEmpty && folderSizes?.driveBytes != nil && folderSizes?.localBytes == nil
                        && macMeasured
                    let macUnverified = !path.isEmpty && folderSizes?.driveBytes != nil && folderSizes?.localBytes == nil
                        && !macMeasured && !localFolders.contains(path) && activity[path] == nil
                        && !pair.includeSubfolders.contains(path)
                    let state = status(pairReport: pairReport, activity: activity[path], live: live, report: report)
                    Divider()
                    folderRow(path: path, pair: pair, status: state, sizes: folderSizes,
                              macAvailability: driveOnly ? .absent : macUnverified ? .unverified : .inScope)
                }
            }
        }
    }

    private func columnHeading(_ title: String, symbol: String, tone: IconTone) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).iconTint(tone)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum MacAvailability { case inScope, absent, unverified }

    private func folderRow(path: String, pair: FolderPair, status: FolderRunStatus, sizes: FolderSizes?,
                           macAvailability: MacAvailability) -> some View {
        let source = if macAvailability == .absent {
            "Absent on Mac"
        } else if macAvailability == .unverified {
            "Mac folder unverified"
        } else if path.isEmpty {
            pair.displayName + " · Root files"
        } else if profile.pairs.count > 1 {
            pair.displayName + " · " + path
        } else {
            path
        }
        let destination = path.isEmpty ? pair.destination : pair.destination + "/" + path
        let size = sizes?.driveBytes
        return FolderActivityColumns {
            VStack(alignment: .leading, spacing: 3) {
                Text(source).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(macAvailability == .inScope ? .primary : .secondary)
                if macAvailability == .inScope {
                    HStack(spacing: 4) {
                        if status != .unknown {
                            Image(systemName: status.symbol).iconTint(status.tone).accessibilityHidden(true)
                            Text(status.label).foregroundStyle(.secondary)
                        }
                        if let localBytes = sizes?.localBytes {
                            if status != .unknown {
                                Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                            }
                            Text(byteLabel(localBytes))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(macAvailability == .inScope ? (path.isEmpty ? pair.source : pair.source + "/" + path) : source)
            VStack(alignment: .leading, spacing: 3) {
                Text(destination)
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if macAvailability == .absent {
                    Label {
                        Text("Drive only")
                    } icon: {
                        Image(systemName: "icloud.fill").iconTint(.driveOnly)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("\(pair.remote) · \(destination)")
            if showsDriveSizes {
                Text(size.map(byteLabel) ?? "—")
                    .monospacedDigit()
                    .foregroundStyle(size == nil ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.callout)
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([
            source,
            macAvailability == .inScope && status != .unknown ? status.label : nil,
            sizes?.localBytes.map { "Mac size: " + byteLabel($0) },
            "Google Drive, \(pair.remote), \(destination)",
            macAvailability == .absent ? "Drive only" : nil,
            size.map { "Drive size: " + byteLabel($0) } ?? "Drive size unavailable"
        ].compactMap { $0 }.joined(separator: ", "))
    }

    private func groups(for pair: FolderPair, observed: Dictionary<String, FolderTransferActivity>.Keys,
                        measured: [String: FolderSizes].Keys, localFolders: Set<String>) -> [String] {
        if !pair.includeSubfolders.isEmpty {
            return Array(Set(pair.includeSubfolders)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        let folders = localFolders.union(observed).union(measured)
        let children = folders.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return (folders.contains("") || children.isEmpty ? [""] : []) + children
    }

    private func status(pairReport: PairReport?, activity: FolderTransferActivity?,
                        live: RunReport?, report: RunReport?) -> FolderRunStatus {
        guard let pairReport else {
            return live?.selectedPairID == nil && live?.state.isActive == true ? .waiting : .unknown
        }
        guard report?.backupSettingsChanged != true else { return .unknown }
        if live == nil {
            guard pairReport.state == .complete,
                  (activity?.completedFiles ?? 0) > 0 else {
                return .unknown
            }
            return .completedLastRun
        }
        switch pairReport.state {
        case .pending: return .waiting
        case .complete: return .complete
        case .running where live?.state == .running:
            if activity?.current.isEmpty == false { return .uploading }
            return .unknown
        case .running where live?.state == .paused, .paused, .quota: return .waiting
        default: return .unknown
        }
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

    private var sizeStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if inventory?.isRefreshing == true {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(inventory?.progressMessage ?? "Measuring folder sizes…")
                }
                .accessibilityElement(children: .combine)
            }
            if let updated = inventory?.refreshedAt ?? inventory?.localMeasuredAt {
                Text("Sizes measured \(updated.formatted(date: .abbreviated, time: .shortened))")
            }
            if let error = inventory?.error {
                Label {
                    Text(error).textSelection(.enabled)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").iconTint(.warning)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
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

/// Every row uses the same widths and can be read as one accessibility element.
private struct FolderActivityColumns: Layout {
    private let spacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(.unspecified).width }
            + spacing * CGFloat(max(0, subviews.count - 1))
        let width = proposal.width ?? ideal
        let widths = columnWidths(for: width, count: subviews.count)
        let height = zip(subviews, widths).map { view, width in
            view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, columnWidths(for: bounds.width, count: subviews.count)) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }

    private func columnWidths(for width: CGFloat, count: Int) -> [CGFloat] {
        guard count > 2 else {
            let pathWidths = max(0, width - spacing)
            return [pathWidths * 0.40, pathWidths * 0.60]
        }
        let sizeWidth = min(105, width / 4)
        let pathWidths = max(0, width - sizeWidth - spacing * 2)
        return [pathWidths * 0.40, pathWidths * 0.60, sizeWidth]
    }
}

private enum FolderRunStatus: Equatable {
    case unknown, waiting, uploading, complete, completedLastRun

    var label: String {
        switch self {
        case .unknown: "Status unknown"
        case .waiting: "Waiting"
        case .uploading: "Uploading"
        case .complete: "Complete"
        case .completedLastRun: "Completed last backup"
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .waiting: "clock"
        case .uploading: "arrow.up.circle.fill"
        case .complete, .completedLastRun: "checkmark.circle.fill"
        }
    }

    var tone: IconTone? {
        switch self {
        case .unknown: nil
        case .waiting: .change
        case .uploading: .mac
        case .complete, .completedLastRun: .drive
        }
    }
}
