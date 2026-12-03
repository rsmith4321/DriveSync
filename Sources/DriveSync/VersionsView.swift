import AppKit
import DriveSyncCore
import SwiftUI

struct VersionsView: View {
    let pair: FolderPair
    @Environment(\.dismiss) private var dismiss
    @State private var snapshots: [ArchiveSnapshot] = []
    @State private var snapshot: ArchiveSnapshot?
    @State private var folders: [String] = []
    @State private var items: [ArchivedItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var restored: URL?
    @State private var restoreTask: Task<Void, Never>?
    @State private var refresh = UUID()

    private struct Location: Hashable {
        let snapshot: ArchiveSnapshot
        let folders: [String]
    }

    private var location: Location? { snapshot.map { Location(snapshot: $0, folders: folders) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Recover Versions").font(.title2.weight(.semibold))
                    Text(pair.destination).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !snapshots.isEmpty {
                Picker("Backup run", selection: Binding(get: { snapshot }, set: {
                    folders = []; items = []; snapshot = $0
                })) {
                    ForEach(snapshots) { entry in
                        Text(entry.date.formatted(date: .abbreviated, time: entry.isDailyArchive ? .omitted : .standard))
                            .tag(Optional(entry))
                    }
                }
            }
            if !folders.isEmpty {
                HStack {
                    Button { folders.removeLast(); items = [] } label: { Label("Back", systemImage: "chevron.left") }
                    Text(folders.joined(separator: " / ")).lineLimit(1).truncationMode(.head)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
                Button("Try Again") { refresh = UUID() }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(snapshots.isEmpty ? "No versions yet" : "No files in this folder",
                                       systemImage: "clock.arrow.circlepath",
                                       description: Text("Older copies of replaced files appear here. Files Mirror removes go to Google Drive's Trash."))
            } else {
                List(items) { item in
                    HStack {
                        Image(systemName: item.isDirectory ? "folder" : "doc")
                        Text(item.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if !item.isDirectory { Text(Format.bytes(item.size)).foregroundStyle(.secondary) }
                        Button(item.isDirectory ? "Open" : "Restore…") {
                            if item.isDirectory { folders.append(item.name); items = [] } else { restore(item) }
                        }.buttonStyle(.bordered)
                    }
                }
            }
            if restoreTask != nil {
                HStack { ProgressView().controlSize(.small); Text("Restoring to your Mac…"); Button("Cancel Restore") { restoreTask?.cancel() } }
            } else if let restored {
                HStack {
                    Text("Restored \(restored.lastPathComponent)").lineLimit(1)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([restored]) }
                }
            }
        }
        .padding(20).frame(minWidth: 560, minHeight: 420)
        .task(id: refresh) {
            loading = true; error = nil
            do {
                let list = try await Versions.snapshots(for: pair)
                try Task.checkCancellation()
                snapshots = list
                if let active = snapshot, list.contains(active) { await load(location) }
                else { folders = []; items = []; snapshot = list.first; if snapshot == nil { loading = false } }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription; loading = false } }
        }
        .task(id: location) { if let location { await load(location) } }
        .onDisappear { restoreTask?.cancel() }
    }

    private func load(_ location: Location?) async {
        guard let location else { return }
        loading = true; error = nil
        do {
            let result = try await Versions.items(in: location.snapshot, pair: pair, folders: location.folders)
            try Task.checkCancellation()
            guard self.location == location else { return }
            items = result; loading = false
        } catch { if !Task.isCancelled && self.location == location { items = []; self.error = error.localizedDescription; loading = false } }
    }

    private func restore(_ item: ArchivedItem) {
        guard let location, restoreTask == nil else { return }
        let panel = NSSavePanel()
        panel.title = "Save Restored Copy"
        panel.prompt = "Restore"
        panel.message = "Choose a new filename or an empty destination. ShootCal Backup keeps existing files."
        panel.nameFieldStringValue = item.name
        guard panel.runModal() == .OK, let output = panel.url else { return }
        restored = nil; error = nil
        restoreTask = Task {
            defer { restoreTask = nil }
            do {
                try await Versions.restore(item, from: location.snapshot, pair: pair, folders: location.folders, to: output)
                restored = output
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
