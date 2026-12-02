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
            Form {
                Section {
                    HStack(alignment: .top, spacing: 16) {
                        localSide
                        Image(systemName: "arrow.right")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 34)
                        driveSide
                    }
                    .padding(.vertical, 4)
                }

                Section("Name") {
                    TextField("Name", text: $pair.name, prompt: Text(pair.source.isEmpty ? "Photos" : URL(fileURLWithPath: pair.source).lastPathComponent))
                        .labelsHidden()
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
                            .frame(maxHeight: 150)
                            HStack {
                                Button("Select All") { pair.includeSubfolders = subfolders }
                                Button("Select None") { pair.includeSubfolders = [] }
                            }
                            .buttonStyle(.link)
                        }
                    } header: {
                        Text("Subfolders")
                    } footer: {
                        Text("New subfolders aren't included until you tick them.").foregroundStyle(.secondary)
                    }
                }

                Section {
                    TextEditor(text: $filtersText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 70)
                } header: {
                    Text("Extra filters (optional)")
                } footer: {
                    Text("One rule per line, like “- *.tmp” to skip or “+ *.jpg” to include. DriveSync always skips .DS_Store, ._ files, Icon files and macOS system folders.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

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
        .frame(width: 720, height: 600)
        .onAppear {
            filtersText = pair.filters.joined(separator: "\n")
            limitSubfolders = !pair.includeSubfolders.isEmpty
            loadSubfolders()
        }
        .sheet(isPresented: $browsing) {
            DriveBrowser(remote: pair.remote, initialPath: pair.destination) { path in
                pair.destination = path
            }
        }
    }

    private var localSide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("On this Mac", systemImage: "laptopcomputer").font(.headline)
            VStack(spacing: 8) {
                Image(systemName: pair.source.isEmpty ? "folder.badge.plus" : "folder.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.blue)
                Text(pair.source.isEmpty ? "Drop a folder here" : pair.source)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .truncationMode(.middle)
                Button(pair.source.isEmpty ? "Choose Folder…" : "Change…") { chooseFolder() }
            }
            .frame(maxWidth: .infinity, minHeight: 130)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(dropTargeted ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: pair.source.isEmpty ? [5] : [])).foregroundStyle(.tertiary))
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
                    DispatchQueue.main.async { setSource(url) }
                }
                return true
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var driveSide: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Google Drive", systemImage: "icloud").font(.headline)
            VStack(spacing: 8) {
                Picker("Connection", selection: $pair.remote) {
                    ForEach(model.connections) { c in Text(c.name).tag(c.name) }
                }
                .labelsHidden()
                Image(systemName: pair.destination.isEmpty ? "icloud.and.arrow.up" : "icloud.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.teal)
                TextField("Folder in Drive", text: $pair.destination, prompt: Text("Photo Archive/All Pictures"))
                    .multilineTextAlignment(.center)
                Button("Browse Drive…") { browsing = true }
                    .disabled(pair.remote.isEmpty)
            }
            .frame(maxWidth: .infinity, minHeight: 130)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        }
        .frame(maxWidth: .infinity)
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
            model.compares[pair.id] = nil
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
                    List(folders) { folder in
                        Label(folder.name, systemImage: "folder.fill")
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { path = folder.path }
                            .contextMenu { Button("Open") { path = folder.path } }
                    }
                }
            }
            Divider()
            HStack {
                Text("Double-click a folder to open it.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose “\(path.isEmpty ? "My Drive" : (path.split(separator: "/").last.map(String.init) ?? path))”") {
                    onChoose(path)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(path.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 560, height: 460)
        .task(id: path) { await load() }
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
