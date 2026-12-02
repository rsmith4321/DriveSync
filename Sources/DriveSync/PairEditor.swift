import AppKit
import DriveSyncCore
import SwiftUI
import UniformTypeIdentifiers

struct PairEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    @State var pair: FolderPair

    @State private var subfolders: [String] = []
    @State private var limitSubfolders = false
    @State private var filtersText = ""
    @State private var browsing = false
    @State private var dropTargeted = false

    init(profile: Profile, pair: FolderPair) {
        self.profile = profile
        _pair = State(initialValue: pair)
    }

    var isNew: Bool { !profile.pairs.contains { $0.id == pair.id } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Form {
                Section("Folders") {
                    LabeledContent("On this Mac") {
                        HStack {
                            Text(pair.source.isEmpty ? "No folder chosen" : (pair.source as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(pair.source.isEmpty ? .secondary : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button(pair.source.isEmpty ? "Choose…" : "Change…") { chooseFolder() }
                        }
                    }
                    Picker("Google account", selection: $pair.remote) {
                        ForEach(model.connections) { c in Text(c.name).tag(c.name) }
                    }
                    LabeledContent("Folder in Drive") {
                        HStack {
                            TextField("Folder in Drive", text: $pair.destination, prompt: Text("Backups/Photos"))
                                .labelsHidden()
                            Button("Browse…") { browsing = true }
                                .disabled(pair.remote.isEmpty)
                        }
                    }
                    TextField("Name", text: $pair.name,
                              prompt: Text(pair.source.isEmpty ? "Photos" : URL(fileURLWithPath: pair.source).lastPathComponent))
                }

                Section {
                    Picker("Mode", selection: $pair.mode) {
                        ForEach(SyncMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Label {
                        Text(pair.mode.explanation)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: pair.mode == .mirror ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            .foregroundStyle(pair.mode == .mirror ? .orange : .green)
                    }
                    .font(.callout)
                } header: {
                    Text("Sync Mode")
                }

                Section {
                    Toggle("Verify file contents with checksums", isOn: $pair.compareByChecksum)
                } header: {
                    Text("Comparison")
                } footer: {
                    Text("Compares file hashes when available, catching changes that keep the same size and modification time. Checking a large folder may take longer.")
                        .foregroundStyle(.secondary)
                }

                if !subfolders.isEmpty {
                    Section {
                        Toggle("Only back up some subfolders", isOn: $limitSubfolders)
                        if limitSubfolders {
                            ScrollView {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                                    ForEach(subfolders, id: \.self) { name in
                                        Toggle(name, isOn: Binding(
                                            get: { pair.includeSubfolders.contains(name) },
                                            set: { on in
                                                if on { pair.includeSubfolders.append(name) } else { pair.includeSubfolders.removeAll { $0 == name } }
                                            }))
                                        .toggleStyle(.checkbox)
                                        .lineLimit(1)
                                    }
                                }
                            }
                            .frame(maxHeight: 140)
                            HStack {
                                Button("Select All") { pair.includeSubfolders = subfolders }
                                Button("Select None") { pair.includeSubfolders = [] }
                            }
                            .controlSize(.small)
                        }
                    } header: {
                        Text("Subfolders")
                    } footer: {
                        Text(limitSubfolders
                             ? "New subfolders aren't included until you tick them."
                             : "Everything inside the folder is backed up, including every subfolder and empty folders.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextEditor(text: $filtersText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 56)
                        .accessibilityLabel("Extra filter rules")
                } header: {
                    Text("Extra Filters")
                } footer: {
                    Text("Optional. One rule per line, like “- *.tmp” to skip or “+ *.jpg” to include. .DS_Store, ._ files, Icon files and macOS system folders are always skipped.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
                    DispatchQueue.main.async { setSource(url) }
                }
                return true
            }

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Pair" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(pair.source.isEmpty || pair.destination.isEmpty || pair.remote.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 640, height: 680)
        .onAppear {
            filtersText = pair.filters.joined(separator: "\n")
            limitSubfolders = !pair.includeSubfolders.isEmpty
            if pair.remote.isEmpty { pair.remote = model.connections.first?.name ?? "" }
            loadSubfolders()
        }
        .sheet(isPresented: $browsing) {
            DriveBrowser(remote: pair.remote, initialPath: pair.destination) { path in
                pair.destination = path
            }
        }
    }

    /// The pair at a glance: Mac folder, mode, Drive folder. Also a drop target for a folder.
    private var header: some View {
        HStack(spacing: 14) {
            endpoint(IconTile(symbol: pair.source.isEmpty ? "folder.badge.plus" : "folder.fill", tint: .blue, size: 40),
                     title: pair.source.isEmpty ? "Choose or drop a folder" : URL(fileURLWithPath: pair.source).lastPathComponent,
                     detail: "On this Mac")
            VStack(spacing: 2) {
                Image(systemName: pair.mode.symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(pair.mode == .mirror ? .red : .secondary)
                Text(pair.mode.label).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 60)
            endpoint(IconTile(symbol: "icloud.fill", tint: .teal, size: 40),
                     title: pair.destination.isEmpty ? "Choose a Drive folder" : (pair.destination.split(separator: "/").last.map(String.init) ?? pair.destination),
                     detail: pair.remote.isEmpty ? "Google Drive" : "Google Drive · \(pair.remote)")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(dropTargeted ? Color.accentColor.opacity(0.12) : Color.clear)
        .navigationTitle(isNew ? "Add Folder Pair" : "Edit Folder Pair")
    }

    private func endpoint(_ tile: IconTile, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder to back up to Google Drive"
        if !pair.source.isEmpty { panel.directoryURL = URL(fileURLWithPath: pair.source) }
        if panel.runModal() == .OK, let url = panel.url { setSource(url) }
    }

    private func setSource(_ url: URL) {
        pair.source = url.path
        pair.includeSubfolders = []
        limitSubfolders = false
        if pair.destination.isEmpty { pair.destination = url.lastPathComponent }
        loadSubfolders()
    }

    private func loadSubfolders() {
        guard !pair.source.isEmpty else { subfolders = []; return }
        let url = URL(fileURLWithPath: pair.source)
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        subfolders = items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func save() {
        pair.filters = filtersText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !limitSubfolders { pair.includeSubfolders = [] }
        if limitSubfolders && pair.includeSubfolders.isEmpty {
            model.alert = "Tick at least one subfolder, or turn off “Only back up some subfolders”."
            return
        }
        var copy = profile
        if let index = copy.pairs.firstIndex(where: { $0.id == pair.id }) {
            copy.pairs[index] = pair
        } else {
            copy.pairs.append(pair)
        }
        if model.save(copy) {
            dismiss()
        }
    }
}

struct DriveBrowser: View {
    @Environment(\.dismiss) private var dismiss
    let remote: String
    let onChoose: (String) -> Void

    @State private var path: String
    @State private var folders: [DriveFolder] = []
    @State private var loading = false
    @State private var error: String?
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var selected: String?

    init(remote: String, initialPath: String, onChoose: @escaping (String) -> Void) {
        self.remote = remote
        self.onChoose = onChoose
        _path = State(initialValue: "")
        _initial = State(initialValue: initialPath)
    }

    @State private var initial: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    path = parent(path)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(path.isEmpty)
                breadcrumbs
                Spacer()
                Button {
                    showNewFolder = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
            }
            .padding(12)
            Divider()
            Group {
                if loading {
                    ProgressView("Loading \(path.isEmpty ? "My Drive" : path)…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error {
                    ContentUnavailableView("Can't open this folder", systemImage: "exclamationmark.icloud", description: Text(error))
                } else if folders.isEmpty {
                    ContentUnavailableView("No folders here", systemImage: "folder", description: Text("Choose this folder, or make a new one."))
                } else {
                    List(folders, id: \.path, selection: $selected) { folder in
                        Label {
                            Text(folder.name)
                        } icon: {
                            Image(systemName: "folder.fill").foregroundStyle(.blue)
                        }
                    }
                    .contextMenu(forSelectionType: String.self) { items in
                        if let item = items.first { Button("Open") { path = item } }
                    } primaryAction: { items in
                        if let item = items.first { path = item }
                    }
                }
            }
            Divider()
            HStack {
                Text("Double-click to open a folder.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose “\(leaf(choice))”") {
                    onChoose(choice)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(choice.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
        .task(id: path) { selected = nil; await load() }
        .onAppear {
            // Open the current destination's parent if it exists.
            if !initial.isEmpty { path = parent(initial) }
        }
        .alert("New Folder", isPresented: $showNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Create") { Task { await makeFolder() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var breadcrumbs: some View {
        let parts = path.split(separator: "/").map(String.init)
        return HStack(spacing: 2) {
            Button("My Drive") { path = "" }.buttonStyle(.link)
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                Button(part) { path = parts[0...index].joined(separator: "/") }.buttonStyle(.link)
            }
        }
        .lineLimit(1)
    }

    /// The highlighted folder, or the open one when nothing is highlighted.
    private var choice: String { selected ?? path }

    private func leaf(_ value: String) -> String {
        value.isEmpty ? "My Drive" : (value.split(separator: "/").last.map(String.init) ?? value)
    }

    private func parent(_ value: String) -> String {
        value.split(separator: "/").dropLast().joined(separator: "/")
    }

    private func load() async {
        loading = true
        error = nil
        do {
            folders = try await Connections.folders(remote, path: path)
        } catch {
            folders = []
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func makeFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        newFolderName = ""
        guard !name.isEmpty else { return }
        let target = path.isEmpty ? name : path + "/" + name
        do {
            try await Connections.makeFolder(remote, path: target)
            path = target
        } catch {
            self.error = error.localizedDescription
        }
    }
}
