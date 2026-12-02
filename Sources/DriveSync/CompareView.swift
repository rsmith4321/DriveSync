import DriveSyncCore
import SwiftUI

extension ItemStatus {
    var color: Color {
        switch self {
        case .new: .green
        case .changed: .orange
        case .same: .secondary
        case .onlyOnDrive: .purple
        }
    }

    var symbol: String {
        switch self {
        case .new: "plus.circle.fill"
        case .changed: "pencil.circle.fill"
        case .same: "equal.circle.fill"
        case .onlyOnDrive: "icloud.circle.fill"
        }
    }
}

struct CompareView: View {
    let pair: FolderPair
    let result: CompareResult
    let onMirror: () -> Void
    let onUpdate: () -> Void
    let running: Bool

    @State private var showSame = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ForEach(ItemStatus.allCases, id: \.self) { status in
                    SummaryChip(status: status, tally: result.tallies[status])
                }
                Spacer()
                Toggle("Show folders with no changes", isOn: $showSame)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            HStack(spacing: 0) {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(ItemStatus.allCases, id: \.self) { status in
                    Text(status.label).frame(width: CompareRow.columnWidth, alignment: .trailing)
                }
                Text("Upload").frame(width: CompareRow.columnWidth + 10, alignment: .trailing)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 28)
            .padding(.bottom, 4)

            List {
                ForEach(visible(result.root.children ?? [])) { node in
                    CompareRow(node: node, showSame: showSame)
                }
                if result.root.hiddenFiles > 0 {
                    Text("…and \(Format.count(result.root.hiddenFiles)) more files").foregroundStyle(.secondary)
                }
                if result.root.children == nil {
                    Text("No files match this pair's filters.").foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)

            HStack {
                Text("Compared \(result.date.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                Spacer()
                if result.tallies.onlyOnDrive.files > 0 {
                    Button("Mirror…", action: onMirror)
                        .disabled(!result.mirrorReady || running)
                        .help(result.mirrorBlockedReason ?? "Also move the files that are only on Drive into _Replaced")
                }
                Button("Update This Pair", action: onUpdate)
                    .buttonStyle(.borderedProminent)
                    .disabled(running || result.tallies.upload.files == 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
    }

    private func visible(_ nodes: [CompareNode]) -> [CompareNode] {
        showSame ? nodes : nodes.filter { !$0.isFolder || $0.tallies.hasDifferences }
    }
}

struct SummaryChip: View {
    let status: ItemStatus
    let tally: Tally

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbol).foregroundStyle(status.color)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Format.count(tally.files)) \(status.label.lowercased())")
                    .fontWeight(.medium)
                    .monospacedDigit()
                if status != .same {
                    Text(Format.bytes(tally.bytes)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(status.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
    }
}

struct CompareRow: View {
    static let columnWidth: CGFloat = 92
    let node: CompareNode
    let showSame: Bool

    var body: some View {
        if node.isFolder, let children = node.children {
            DisclosureGroup {
                ForEach(children.filter { showSame || !$0.isFolder || $0.tallies.hasDifferences }) { child in
                    CompareRow(node: child, showSame: showSame)
                }
                if node.hiddenFiles > 0 {
                    Text("…and \(Format.count(node.hiddenFiles)) more changed files")
                        .foregroundStyle(.secondary)
                }
            } label: {
                content
            }
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 0) {
            Label {
                Text(node.name).lineLimit(1).truncationMode(.middle)
            } icon: {
                if node.isFolder {
                    Image(systemName: "folder.fill").foregroundStyle(.blue)
                } else if let status = node.status {
                    Image(systemName: status.symbol).foregroundStyle(status.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(ItemStatus.allCases, id: \.self) { status in
                let files = node.tallies[status].files
                Text(files == 0 ? "" : (node.isFolder ? Format.count(files) : status.label))
                    .foregroundStyle(status == .same ? .secondary : status.color)
                    .frame(width: Self.columnWidth, alignment: .trailing)
            }
            let upload = node.tallies.upload.bytes
            Text(upload > 0 ? Format.bytes(upload) : "")
                .foregroundStyle(.secondary)
                .frame(width: Self.columnWidth + 10, alignment: .trailing)
        }
        .monospacedDigit()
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
        VStack(alignment: .leading, spacing: 14) {
            Label("Mirror “\(review.pair.displayName)”", systemImage: "exclamationmark.triangle.fill")
                .font(.title2.weight(.semibold))
                .symbolRenderingMode(.multicolor)
            Text("Mirror uploads new and changed files, then removes these \(Format.count(Int64(review.result.removals.count))) files (\(Format.bytes(review.result.tallies.onlyOnDrive.bytes))) from Drive because they're no longer in “\(review.pair.source)”.")
            Text("Nothing is permanently deleted: each file moves to “\(PairRules.backupPath(for: review.pair.destination))” in your Drive. If the list changes before the run starts, DriveSync stops and asks you to compare again.")
                .foregroundStyle(.secondary)
            List(review.result.removals, id: \.self) { path in
                Label(path, systemImage: "icloud")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minHeight: 220)
            .listStyle(.bordered)
            Toggle("I checked this list. Move these files out of “\(review.pair.destination)”.", isOn: $understood)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Run Mirror") {
                    onConfirm()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(!understood)
            }
        }
        .padding(22)
        .frame(width: 620, height: 560)
    }
}
