import Foundation
import SwiftUI

struct FolderScopeSelection: Equatable {
    enum Mode: String, CaseIterable {
        case whole = "Whole Folder"
        case selected = "Only Selected Subfolders"
    }

    var mode: Mode
    let originalMode: Mode
    var includes: Set<String>
    var excludes: Set<String>

    init(includes: [String], excludes: [String]) {
        originalMode = includes.isEmpty ? .whole : .selected
        mode = originalMode
        self.includes = Set(includes)
        self.excludes = Set(excludes)
    }

    var canSave: Bool { mode == .whole || !includes.isEmpty }
    var broadensLegacyScope: Bool { originalMode == .selected && mode == .whole }
    var savedIncludes: [String] { mode == .whole ? [] : includes.sorted() }
    var savedExcludes: [String] { excludes.sorted() }

    func parentExcludes(_ path: String) -> Bool {
        excludes.contains { path.hasPrefix($0 + "/") }
    }

    func hasExcludedDescendants(_ path: String) -> Bool {
        excludes.contains { $0.hasPrefix(path + "/") }
    }

    func isIncluded(_ path: String) -> Bool {
        guard !excludes.contains(path), !parentExcludes(path) else { return false }
        return mode == .whole || includes.contains(path)
    }

    mutating func setIncluded(_ included: Bool, path: String) {
        if mode == .selected {
            if included { includes.insert(path) } else { includes.remove(path) }
        } else if !parentExcludes(path) {
            if included { excludes.remove(path) } else { excludes.insert(path) }
        }
    }
}

struct LocalFolderEntry: Identifiable, Sendable {
    let name: String
    let path: String
    var id: String { path }
}

/// File I/O runs on this actor's executor. Each request reads just one level.
actor LocalFolderListing {
    func children(of parent: String, under source: URL) throws -> [LocalFolderEntry] {
        try Task.checkCancellation()
        let directory = parent.isEmpty ? source : source.appendingPathComponent(parent, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        var folders: [LocalFolderEntry] = []
        for url in urls {
            try Task.checkCancellation()
            guard let properties = try? url.resourceValues(forKeys: keys),
                  properties.isDirectory == true, properties.isSymbolicLink != true else { continue }
            let name = url.lastPathComponent
            folders.append(LocalFolderEntry(name: name, path: parent.isEmpty ? name : parent + "/" + name))
        }
        return folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct FolderScopeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let source: URL
    let onDone: (FolderScopeSelection) -> Void
    @State var selection: FolderScopeSelection
    @State private var listing = LocalFolderListing()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Folders to Back Up").font(.title2.weight(.semibold))
                Text(source.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(source.path)
                Picker("Folder scope", selection: $selection.mode) {
                    ForEach(FolderScopeSelection.Mode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text(selection.mode == .whole
                     ? "Uncheck any folder to skip it and everything inside it. New folders are included automatically unless they are inside an excluded folder."
                     : "Check the top-level subfolders to back up. New top-level folders need to be added here. Saved exclusions still apply.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if selection.broadensLegacyScope {
                    Label("Whole Folder also includes files directly in the source folder and previously unchecked subfolders. Your saved exclusions still apply.",
                          systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if selection.mode == .selected && !selection.includes.isEmpty {
                        savedPaths(selection.includes.sorted(), title: "Saved Selected Subfolders") { selection.includes.remove($0) }
                    }
                    if !selection.excludes.isEmpty {
                        savedPaths(selection.savedExcludes, title: "Saved Exclusions") { selection.excludes.remove($0) }
                    }
                    LocalFolderBranch(source: source, path: "", depth: 0, listing: listing, selection: $selection)
                }
                .padding(16)
            }
            Divider()
            HStack {
                if !selection.canSave {
                    Text("Select at least one subfolder.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") { onDone(selection); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(!selection.canSave)
            }
            .padding(16)
        }
        .frame(width: 600, height: 520)
    }

    private func savedPaths(_ paths: [String], title: String, remove: @escaping (String) -> Void) -> some View {
        DisclosureGroup("\(title) (\(paths.count))") {
            VStack(alignment: .leading, spacing: 5) {
                Text("Saved paths stay listed here if a folder is moved, missing, or on a disconnected drive.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(paths, id: \.self) { path in
                    HStack {
                        Text(path).lineLimit(1).truncationMode(.middle).help(path)
                        Spacer()
                        Button("Remove") { remove(path) }.controlSize(.small)
                            .accessibilityLabel("Remove \(path) from \(title)")
                    }
                }
            }
            .padding(.vertical, 5)
        }
        .padding(.bottom, 4)
    }
}

private struct LocalFolderBranch: View {
    let source: URL
    let path: String
    let depth: Int
    let listing: LocalFolderListing
    @Binding var selection: FolderScopeSelection
    @State private var rows: [LocalFolderEntry]?
    @State private var error: String?
    @State private var refresh = UUID()

    var body: some View {
        Group {
            if let error {
                HStack {
                    Text(error).foregroundStyle(.secondary)
                    Button("Try Again") { refresh = UUID() }.controlSize(.small)
                }
                .padding(.leading, indentation)
            } else if let rows {
                if rows.isEmpty {
                    Text("No subfolders").foregroundStyle(.secondary).padding(.leading, indentation)
                } else {
                    if depth == 0, selection.mode == .selected {
                        HStack {
                            Button("Select All") { selection.includes.formUnion(rows.map(\.path)) }
                            Button("Select None") { selection.includes.removeAll() }
                        }
                        .controlSize(.small)
                        .padding(.bottom, 4)
                    }
                    ForEach(rows) { row in
                        LocalFolderRow(source: source, entry: row, depth: depth, listing: listing, selection: $selection)
                    }
                }
            } else {
                ProgressView("Loading folders…").controlSize(.small).padding(.leading, indentation)
            }
        }
        .task(id: refresh) {
            error = nil
            do {
                let children = try await listing.children(of: path, under: source)
                try Task.checkCancellation()
                rows = children
            } catch is CancellationError {
                // The row collapsed or the editor closed.
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private var indentation: CGFloat { CGFloat(min(depth, 12)) * 16 + 23 }
}

private struct LocalFolderRow: View {
    let source: URL
    let entry: LocalFolderEntry
    let depth: Int
    let listing: LocalFolderListing
    @Binding var selection: FolderScopeSelection
    @State private var expanded = false

    var body: some View {
        HStack(spacing: 7) {
            if selection.mode == .whole {
                Button {
                    expanded.toggle()
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).frame(width: 16)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(entry.path)")
            }
            Toggle(isOn: Binding(get: { selection.isIncluded(entry.path) },
                                 set: { selection.setIncluded($0, path: entry.path) })) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            .help(entry.path)
            .accessibilityLabel(entry.path)
            .disabled(selection.parentExcludes(entry.path) || (selection.mode == .selected && selection.excludes.contains(entry.path)))
            if selection.mode == .selected && selection.excludes.contains(entry.path) {
                Text("Excluded").font(.caption).foregroundStyle(.secondary)
            } else if selection.isIncluded(entry.path) && selection.hasExcludedDescendants(entry.path) {
                Text("Contains exclusions").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(min(depth, 12)) * 16)
        .frame(minHeight: 24)
        if expanded, selection.mode == .whole {
            LocalFolderBranch(source: source, path: entry.path, depth: depth + 1, listing: listing, selection: $selection)
        }
    }
}
