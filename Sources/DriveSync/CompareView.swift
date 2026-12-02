import DriveSyncCore
import SwiftUI

extension ItemStatus {
    func color(mirror: Bool) -> Color {
        switch self {
        case .new: .green
        case .changed: .orange
        case .same: .secondary
        case .onlyOnDrive: mirror ? .red : .purple
        }
    }

    func symbol(mirror: Bool) -> String {
        switch self {
        case .new: "plus.circle.fill"
        case .changed: "pencil.circle.fill"
        case .same: "equal.circle.fill"
        case .onlyOnDrive: mirror ? "minus.circle.fill" : "icloud.circle.fill"
        }
    }

    func title(mirror: Bool) -> String {
        self == .onlyOnDrive && mirror ? "To Remove" : label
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
            "Uploads new and changed files. Never removes anything from Drive, so files you delete on your Mac stay on Drive."
        case .mirror:
            "Makes Drive match this folder. Files you delete on your Mac are moved out of the Drive folder into “\(PairRules.reserved)”, never deleted outright. A run that would remove more than \(Engine.unattendedRemovalLimit.formatted()) files waits for you to review the list."
        }
    }
}

struct CompareView: View {
    let pair: FolderPair
    let result: CompareResult
    let onMirror: () -> Void
    let onUpdate: () -> Void
    let onCompare: () -> Void
    let running: Bool

    @State private var showSame = false
    @State private var rows: [CompareNode] = []

    private var mirror: Bool { pair.mode == .mirror }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(ItemStatus.allCases, id: \.self) { status in
                    SummaryChip(status: status, tally: result.tallies[status], mirror: mirror)
                }
                Spacer(minLength: 12)
                Toggle("Show unchanged folders", isOn: $showSame)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Table(rows, children: \.children) {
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
                TableColumn("To Upload") { node in
                    let bytes = node.tallies.upload.bytes
                    Text(bytes > 0 ? Format.bytes(bytes) : "")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(min: 80, ideal: 100, max: 130)
                .alignment(.trailing)
            }
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView(result.tallies.hasDifferences ? "Nothing to show" : "Everything matches",
                                           systemImage: result.tallies.hasDifferences ? "line.3.horizontal.decrease.circle" : "checkmark.circle",
                                           description: Text(result.tallies.hasDifferences ? "Turn on “Show unchanged folders” to see the whole tree." : "Drive already has every file in this folder."))
                }
            }

            Divider()
            footer
        }
        .task(id: showSame) { rows = filtered(result.root.children ?? []) }
        .onChange(of: result) { rows = filtered(result.root.children ?? []) }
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
            }
            Spacer()
            Button {
                onCompare()
            } label: {
                Label("Compare Again", systemImage: "arrow.clockwise")
            }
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
                    .help(result.mirrorBlockedReason ?? "Check the \(removals.formatted()) files Mirror moves to \(PairRules.reserved), then run it")
            } else {
                Button("Mirror Now", action: onUpdate)
                    .buttonStyle(.borderedProminent)
                    .disabled(running || result.tallies.upload.files == 0)
            }
        } else {
            if removals > 0 {
                Button("Mirror Once…", action: onMirror)
                    .disabled(!result.mirrorReady || running)
                    .help(result.mirrorBlockedReason ?? "Also move the \(removals.formatted()) files that are only on Drive into \(PairRules.reserved), this time only")
            }
            Button("Update Now", action: onUpdate)
                .buttonStyle(.borderedProminent)
                .disabled(running || result.tallies.upload.files == 0)
        }
    }

    private func filtered(_ nodes: [CompareNode]) -> [CompareNode] {
        nodes.compactMap { node in
            guard node.isFolder else { return node }
            guard showSame || node.tallies.hasDifferences else { return nil }
            var copy = node
            if let children = node.children {
                let kept = filtered(children)
                copy.children = kept.isEmpty ? nil : kept
            }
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
                Image(systemName: "folder.fill").foregroundStyle(.blue)
            } else if let status = node.status {
                Image(systemName: status.symbol(mirror: mirror)).foregroundStyle(status.color(mirror: mirror))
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
        .foregroundStyle(status == .same ? .secondary : status.color(mirror: mirror))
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
                .foregroundStyle(status.color(mirror: mirror))
                .font(.title3)
            VStack(alignment: .leading, spacing: 0) {
                Text(Format.count(tally.files))
                    .font(.headline)
                    .monospacedDigit()
                Text(status == .same ? status.title(mirror: mirror) : "\(status.title(mirror: mirror)) · \(Format.bytes(tally.bytes))")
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
                IconTile(symbol: "equal", tint: .red, size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mirror “\(review.pair.displayName)”")
                        .font(.title2.weight(.semibold))
                    Text("Uploads new and changed files, then moves these \(Format.count(Int64(review.result.removals.count))) files (\(Format.bytes(review.result.tallies.onlyOnDrive.bytes))) out of “\(review.pair.destination)” because they're no longer on your Mac.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Nothing is deleted outright. Each file moves to “\(PairRules.backupPath(for: review.pair.destination))” in your Drive. If the list changes before the run starts, DriveSync stops and asks you to compare again.")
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
                    Image(systemName: "minus.circle.fill").foregroundStyle(.red)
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
