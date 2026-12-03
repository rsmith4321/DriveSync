import AppKit
import DriveSyncCore
import SwiftUI
import UniformTypeIdentifiers

struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false
    @State private var importing = false
    @State private var showingGuide = false
    @State private var connectAfterGuide = false
    @State private var removing: Connection?

    var body: some View {
        VStack(spacing: 0) {
            if model.connections.isEmpty {
                ContentUnavailableView {
                    Label("Connect Google Drive", systemImage: "link.icloud")
                } description: {
                    Text("Sign in to the Google account your backups go to. You can also import a Google Drive remote from rclone.")
                } actions: {
                    Button("Connect Google Drive…") { connecting = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    Button("Google Drive Setup Guide…") { showingGuide = true }
                    Button("Import from rclone…") { importing = true }
                }
            } else {
                List {
                    Section {
                        ForEach(model.connections) { connection in
                            HStack(spacing: 12) {
                                Image(systemName: "icloud.fill").font(.title2).iconTint(.drive)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(connection.name).fontWeight(.medium)
                                    Text("\(connection.accessDescription) · \(connection.imported ? "imported from rclone" : "signed in") \(connection.addedAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Remove…") { removing = connection }
                                    .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 4)
                        }
                    } footer: {
                        Text("Sign-in tokens are kept in your login Keychain, never in a file.")
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Google Drive")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    showingGuide = true
                } label: {
                    Label("Google Drive Setup", systemImage: "questionmark.circle")
                }
                Button("Import from rclone…") { importing = true }
                Button {
                    connecting = true
                } label: {
                    Label("Connect Google Drive", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $connecting) { ConnectSheet() }
        .sheet(isPresented: $importing) { ImportSheet() }
        .sheet(isPresented: $showingGuide, onDismiss: {
            if connectAfterGuide {
                connectAfterGuide = false
                connecting = true
            }
        }) {
            GoogleDriveSetupGuide { connectAfterGuide = true }
        }
        .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove Connection", role: .destructive) {
                if let removing {
                    do { try Connections.remove(removing.name); model.reload() } catch { model.alert = error.localizedDescription }
                }
            }
        } message: {
            Text("ShootCal Backup forgets this sign-in. Nothing in Google Drive changes.")
        }
    }
}

struct ConnectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = "gdrive"
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var fullAccess = false
    @State private var quickSetup = false
    @State private var showingGuide = false
    @State private var choosingClient = false
    @State private var signIn: Task<Void, Never>?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Connect Google Drive").font(.title2.weight(.semibold))
                    Text(quickSetup ? "Sign in with Google. Nothing to set up."
                                    : "Use a Desktop app OAuth client from your own Google Cloud project.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !quickSetup {
                    Button("Setup Guide…") { showingGuide = true }
                        .disabled(signIn != nil)
                }
            }
            .padding(20)
            Divider()
            Form {
                Section {
                    Picker("How to connect", selection: $quickSetup) {
                        Text("Your own Google API client (recommended)").tag(false)
                        Text("Quick setup with ShootCal").tag(true)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    Text(quickSetup
                         ? "Uses ShootCal's Google sign-in. It can see only the files this app uploads, so start a new backup folder, and its Google request quota is shared with other quick-setup users. Google's per-account limits (750 GB a day, and how many new files a second) are the same either way."
                         : "A few minutes in Google Cloud, once. The connection gets its own request quota that nobody else uses, and it can have full Drive access, so it can back up into folders already on Drive. Google's per-account limits (750 GB a day, and how many new files a second) are the same either way.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if quickSetup, QuickSetup.client == nil {
                        Text("Quick setup isn't available in this build.").font(.callout).foregroundStyle(.orange)
                    }
                }
                if quickSetup {
                    Section {
                        TextField("Connection name", text: $name)
                    }
                } else {
                Section {
                    Button("Choose Downloaded Client JSON…") { choosingClient = true }
                    TextField("Connection name", text: $name)
                    TextField("Client ID", text: $clientID, prompt: Text("1234-abc.apps.googleusercontent.com"))
                    SecureField("Client secret", text: $clientSecret)
                } header: {
                    Text("OAuth Client")
                } footer: {
                    Text("Choose Google’s downloaded OAuth client file or paste the two values here. Keep the file and secret private.")
                }
                Section {
                    Picker("Drive access", selection: $fullAccess) {
                        Text("Limited Access").tag(false)
                        Text("Full Drive Access").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(fullAccess
                         ? "Browse existing folders and compare against files already on Drive. Google grants this connection access to all Drive files that your account can manage."
                         : "Use a new backup folder created in ShootCal Backup. This connection can access files and folders created with this OAuth client. Your existing Drive folders may not appear.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                }
            }
            .formStyle(.grouped)
            .disabled(signIn != nil)

            if signIn != nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finish Google consent in your browser, then return to ShootCal Backup.")
                        .font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], 16)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], 16)
            }

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sign In with Google…") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(signIn != nil || name.isEmpty
                              || (quickSetup ? QuickSetup.client == nil : clientID.isEmpty || clientSecret.isEmpty))
            }
            .padding(16)
        }
        .frame(width: 620, height: 640)
        .sheet(isPresented: $showingGuide) { GoogleDriveSetupGuide() }
        .fileImporter(isPresented: $choosingClient, allowedContentTypes: [.json]) { loadClient($0) }
        .onDisappear {
            signIn?.cancel()
            clientSecret = ""
        }
    }

    private func loadClient(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let client = try DesktopOAuthClient.load(from: url)
            clientID = client.clientID
            clientSecret = client.clientSecret
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func connect() {
        error = nil
        signIn = Task {
            defer { signIn = nil }
            do {
                if quickSetup {
                    guard let client = QuickSetup.client else {
                        self.error = "Quick setup isn't available in this build."
                        return
                    }
                    try await Connections.connect(name: name, clientID: client.clientID, clientSecret: client.clientSecret,
                                                  fullAccess: false)
                } else {
                    try await Connections.connect(name: name, clientID: clientID, clientSecret: clientSecret, fullAccess: fullAccess)
                }
                clientSecret = ""
                model.reload()
                dismiss()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var config = Connections.defaultRcloneConfig
    @State private var remotes: [String] = []
    @State private var choice = ""
    @State private var connectionName = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from rclone").font(.title2.weight(.semibold))
            Text("Choose a Google Drive remote with a saved sign-in. ShootCal Backup uses its existing access and settings. If you need to locate the config file, run rclone config file in Terminal.")
                .foregroundStyle(.secondary)
            HStack {
                Text(config.path).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose File…") { chooseConfig() }
            }
            Picker("Remote", selection: $choice) {
                ForEach(remotes, id: \.self) { Text($0).tag($0) }
            }
            .disabled(remotes.isEmpty)
            TextField("Connection name", text: $connectionName)
                .disabled(remotes.isEmpty)
                .help("Choose a unique name using letters, numbers, and underscores")
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if remotes.isEmpty {
                Text("No Google Drive remotes found in this file.").foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { importRemote() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(choice.isEmpty || !Connections.isValidName(connectionName) || isExistingName(connectionName))
            }
        }
        .padding(22)
        .frame(width: 520, height: 325)
        .onAppear(perform: load)
        .onChange(of: choice) { updateConnectionName() }
    }

    private func load() {
        do {
            remotes = try Connections.importable(from: config)
            choice = remotes.first { !isExistingName($0) } ?? remotes.first ?? ""
            updateConnectionName()
            error = nil
        } catch {
            remotes = []
            self.error = error.localizedDescription
        }
    }

    private func isExistingName(_ name: String) -> Bool {
        model.connections.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func updateConnectionName() {
        connectionName = choice
        var suffix = 2
        while isExistingName(connectionName) {
            let ending = "_\(suffix)"
            connectionName = String(choice.prefix(60 - ending.count)) + ending
            suffix += 1
        }
    }

    private func chooseConfig() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.directoryURL = config.deletingLastPathComponent()
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            config = url
            load()
        }
    }

    private func importRemote() {
        do {
            try Connections.importRemote(choice, from: config, as: connectionName)
            model.reload()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
