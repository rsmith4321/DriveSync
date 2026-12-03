import DriveSyncCore
import SwiftUI

extension ItemStatus {
    func iconTone(mirror: Bool) -> IconTone? {
        switch self {
        case .new: .drive
        case .changed: .change
        case .same: nil
        case .newerOnDrive: .mac
        case .onlyOnDrive: mirror ? .archive : .driveOnly
        }
    }

    func symbol(mirror: Bool) -> String {
        switch self {
        case .new: "plus.circle.fill"
        case .changed: "pencil.circle.fill"
        case .same: "equal.circle.fill"
        case .newerOnDrive: "clock.arrow.circlepath"
        case .onlyOnDrive: mirror ? "minus.circle.fill" : "icloud.circle.fill"
        }
    }

    func title(mirror: Bool) -> String {
        self == .onlyOnDrive && mirror ? "To Trash" : label
    }
}

extension SyncMode {
    var symbol: String {
        switch self {
        case .update: "arrow.right"
        case .mirror: "equal"
        }
    }

    var explanation: String {
        switch self {
        case .update:
            "Uploads new and changed files from your Mac. Never removes anything from Drive, and keeps newer Drive copies."
        case .mirror:
            "Makes Drive match your Mac. Be careful: any file in the Drive folder that isn't in the Mac folder moves to Google Drive's Trash, including files you added in Drive. Google empties its Trash after 30 days. Replaced copies stay in Recover Versions, and runs that would remove more than \(Engine.unattendedRemovalLimit.formatted()) files need a review first."
        }
    }
}

struct CompareView: View {
    let pair: FolderPair
    let result: CompareResult
    let onMirror: () -> Void
    let onUpdate: () -> Void
    let onCompare: () -> Void
    let onRecover: () -> Void
    let onExclude: (CompareNode) -> Void
    let running: Bool

    @State private var query = ""
    @State private var selectedStatus: ItemStatus?
    @State private var selectedPath: CompareNode.ID?
    @State private var exclusion: CompareNode?
    @State private var rows: [CompareNode] = []

    private var mirror: Bool { pair.mode == .mirror }
    private var statuses: [ItemStatus] {
        ItemStatus.allCases.filter { !mirror || $0 != .newerOnDrive }
    }
    private var isFiltering: Bool { selectedStatus != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(statuses, id: \.self) { status in
                        SummaryChip(status: status, tally: result.tallies[status], mirror: mirror)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .padding(.vertical, 10)

            filterBar

            Table(rows, children: \.children, selection: $selectedPath) {
                TableColumn("Name") { node in
                    NameCell(node: node, mirror: mirror)
                }
                .width(min: 220, ideal: 360)
                TableColumn(ItemStatus.new.title(mirror: mirror)) { node in
                    CountCell(node: node, status: .new, mirror: mirror)
                }
                .width(min: 70, ideal: 90, max: 120)
                .alignment(.trailing)
                TableColumn(ItemStatus.changed.title(mirror: mirror)) { node in
                    CountCell(node: node, status: .changed, mirror: mirror)
                }
                .width(min: 70, ideal: 90, max: 120)
                .alignment(.trailing)
                TableColumn(ItemStatus.same.title(mirror: mirror)) { node in
                    CountCell(node: node, status: .same, mirror: mirror)
                }
                .width(min: 70, ideal: 90, max: 120)
                .alignment(.trailing)
                TableColumn(ItemStatus.onlyOnDrive.title(mirror: mirror)) { node in
                    CountCell(node: node, status: .onlyOnDrive, mirror: mirror)
                }
                .width(min: 70, ideal: 90, max: 120)
                .alignment(.trailing)
                TableColumn(ItemStatus.newerOnDrive.label) { node in
                    CountCell(node: node, status: .newerOnDrive, mirror: mirror)
                }
                .width(min: 100, ideal: 110, max: 140)
                .alignment(.trailing)
                TableColumn("To Upload") { node in
                    let bytes = node.tallies.upload.bytes
                    Text(bytes > 0 ? Format.bytes(bytes) : "")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(min: 80, ideal: 100, max: 130)
                .alignment(.trailing)
            }
            .contextMenu(forSelectionType: CompareNode.ID.self) { ids in
                if let id = ids.first, let node = row(id, in: rows) {
                    Button(node.isFolder ? "Exclude Folder…" : "Exclude File…") { exclusion = node }
                        .disabled(running)
                }
            }
            .overlay {
                if rows.isEmpty, isFiltering {
                    ContentUnavailableView("No Matching Rows", systemImage: "magnifyingglass",
                                           description: Text(selectedStatus == .same
                                                             ? "The Same total includes unchanged files directly inside the selected folder."
                                                             : "Try another search term or status."))
                } else if rows.isEmpty {
                    ContentUnavailableView(result.pendingFolderCreations > 0 ? "Folders to Create" : "No File Differences",
                                           systemImage: result.pendingFolderCreations > 0 ? "folder.badge.plus" : "checkmark.circle",
                                           description: Text(result.pendingFolderCreations > 0
                                                             ? "The next backup creates those folders in Drive."
                                                             : "Choose Same in the status filter to see unchanged folder totals."))
                }
            }

            Divider()
            footer
        }
        .onChange(of: result.date, initial: true) { refreshRows() }
        .onChange(of: selectedStatus) { refreshRows() }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { refreshRows() }
        }
        .alert("Leave out of this backup?",
               isPresented: Binding(get: { exclusion != nil }, set: { if !$0 { exclusion = nil } }),
               presenting: exclusion) { node in
            Button("Exclude") { onExclude(node) }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text("“\(node.path)” will be skipped by Compare, Update and Mirror for “\(pair.displayName)”. Existing copies on your Mac and in Drive stay where they are.")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            TextField("Search names and paths", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
                .help("Search the files shown in Compare")
            Picker("Status", selection: $selectedStatus) {
                Text("All Differences").tag(ItemStatus?.none)
                ForEach(statuses, id: \.self) { status in
                    Text(status.title(mirror: mirror)).tag(Optional(status))
                }
            }
            .fixedSize()
            if selectedStatus == .same {
                Text("Unchanged files are counted by folder.")
                    .foregroundStyle(.secondary)
            } else if result.root.hiddenFiles > 0 {
                Text("\(result.root.hiddenFiles.formatted()) additional files in the root folder")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: mirror ? "equal.circle" : "arrow.right.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(pair.mode.label) mode")
                    .font(.callout.weight(.medium))
                Text("Compared at \(result.date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if result.pendingFolderCreations > 0 {
                    Text("\(result.pendingFolderCreations.formatted()) folders to create")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if mirror, let reason = result.mirrorBlockedReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            Button("Recover Versions…", action: onRecover)
                .disabled(running)
            Button {
                onCompare()
            } label: {
                Label("Compare Again", systemImage: "arrow.clockwise")
            }
            .disabled(running)
            primaryButtons
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var primaryButtons: some View {
        let removals = result.removals.count
        if mirror {
            if removals > 0 {
                Button("Review and Mirror…", action: onMirror)
                    .buttonStyle(.borderedProminent)
                    .disabled(!result.mirrorReady || running)
                    .help(result.mirrorBlockedReason ?? "Review the \(removals.formatted()) files that will move to Google Drive's Trash")
            } else {
                Button("Mirror Now", action: onMirror)
                    .buttonStyle(.borderedProminent)
                    .disabled(running || !result.hasUpdates || !result.mirrorReady)
            }
        } else {
            if removals > 0 {
                Button("Mirror Once…", action: onMirror)
                    .disabled(!result.mirrorReady || running)
                    .help(result.mirrorBlockedReason ?? "Also move the \(removals.formatted()) files that are only on Drive to Google Drive's Trash, this time only")
            }
            Button("Update Now", action: onUpdate)
                .buttonStyle(.borderedProminent)
                .disabled(running || !result.hasUpdates)
        }
    }

    private func refreshRows() {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = filtered(result.root.children ?? [], search: search)
    }

    private func row(_ id: CompareNode.ID, in nodes: [CompareNode]) -> CompareNode? {
        for node in nodes {
            if node.id == id { return node }
            if let children = node.children, let match = row(id, in: children) { return match }
        }
        return nil
    }

    private func filtered(_ nodes: [CompareNode], search: String) -> [CompareNode] {
        nodes.compactMap { node -> CompareNode? in
            let pathMatches = search.isEmpty || node.path.localizedStandardContains(search)
            if let status = node.status {
                guard pathMatches else { return nil }
                if let filter = selectedStatus { return status == filter ? node : nil }
                return status == .same ? nil : node
            }
            let kept = filtered(node.children ?? [], search: search)
            let tallyMatches: Bool
            if let filter = selectedStatus {
                tallyMatches = node.tallies[filter].files > 0
            } else {
                tallyMatches = node.tallies.hasDifferences
            }
            guard !kept.isEmpty || (pathMatches && tallyMatches) else { return nil }
            var copy = node
            copy.children = kept.isEmpty ? nil : kept
            return copy
        }
    }
}

private struct NameCell: View {
    let node: CompareNode
    let mirror: Bool

    var body: some View {
        HStack(spacing: 6) {
            if node.isFolder {
                Image(systemName: "folder.fill").iconTint(.mac)
            } else if let status = node.status {
                Image(systemName: status.symbol(mirror: mirror)).iconTint(status.iconTone(mirror: mirror))
            }
            Text(node.name).lineLimit(1).truncationMode(.middle)
            if node.hiddenFiles > 0 {
                Text("+\(Format.count(node.hiddenFiles)) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CountCell: View {
    let node: CompareNode
    let status: ItemStatus
    let mirror: Bool

    var body: some View {
        let files = node.tallies[status].files
        Group {
            if files == 0 {
                Text("")
            } else if node.isFolder {
                Text(Format.count(files))
            } else {
                Image(systemName: "checkmark")
                    .accessibilityLabel(status.title(mirror: mirror))
            }
        }
        .iconTint(status.iconTone(mirror: mirror))
        .monospacedDigit()
    }
}

struct SummaryChip: View {
    let status: ItemStatus
    let tally: Tally
    let mirror: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: status.symbol(mirror: mirror))
                .iconTint(status.iconTone(mirror: mirror))
                .font(.title3)
            VStack(alignment: .leading, spacing: 0) {
                Text(Format.count(tally.files))
                    .font(.headline)
                    .monospacedDigit()
                Text(status == .same || status == .newerOnDrive
                     ? status.title(mirror: mirror)
                     : "\(status.title(mirror: mirror)) · \(Format.bytes(tally.bytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct MirrorReview: Identifiable {
    var id: UUID { pair.id }
    let pair: FolderPair
    let result: CompareResult
}

struct MirrorReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: MirrorReview
    let onConfirm: () -> Void
    @State private var understood = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                IconTile(symbol: "equal", tone: .archive, size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mirror “\(review.pair.displayName)”")
                        .font(.title2.weight(.semibold))
                    Text("Mirror uploads differing Mac copies and moves these \(Format.count(Int64(review.result.removals.count))) Drive-only files (\(Format.bytes(review.result.tallies.onlyOnDrive.bytes))) from “\(review.pair.destination)” to Google Drive's Trash.")
                        .fixedSize(horizontal: false, vertical: true)
                    if review.pair.mode == .update, review.result.tallies.newerOnDrive.files > 0 {
                        let newer = review.result.tallies.newerOnDrive.files.formatted()
                        Text("Mirror can also replace \(newer) newer Drive copies with the Mac versions.")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Restore a removed file from the Trash at drive.google.com within 30 days, before Google empties it. If the removal list changes before the run starts, compare again to review the new list.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)

            List(review.result.removals, id: \.self) { path in
                Label {
                    Text(path).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "minus.circle.fill").iconTint(.archive)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .padding(.horizontal, 20)

            Toggle("I checked this list", isOn: $understood)
                .padding(.horizontal, 20)
                .padding(.top, 12)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Mirror \(Format.count(Int64(review.result.removals.count))) Files") {
                    onConfirm()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .keyboardShortcut(.defaultAction)
                .disabled(!understood)
            }
            .padding(20)
        }
        .frame(width: 620, height: 560)
    }
}
