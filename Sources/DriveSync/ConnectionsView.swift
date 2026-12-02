import AppKit
import DriveSyncCore
import SwiftUI

struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false
    @State private var importing = false
    @State private var removing: Connection?

    var body: some View {
        VStack(spacing: 0) {
            if model.connections.isEmpty {
                ContentUnavailableView {
                    Label("Connect Google Drive", systemImage: "link.icloud")
                } description: {
                    Text("DriveSync signs in with your own Google Cloud OAuth client, so your uploads don't share a quota with anyone else. You can also import a Google Drive remote you already use with rclone.")
                } actions: {
                    Button("Connect Google Drive…") { connecting = true }.buttonStyle(.borderedProminent)
                    Button("Import from rclone…") { importing = true }
                }
            } else {
                List {
                    Section {
                        ForEach(model.connections) { connection in
                            HStack(spacing: 12) {
                                Image(systemName: "icloud.fill").font(.title2).foregroundStyle(.teal)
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
        .navigationTitle("Connections")
        .toolbar {
            ToolbarItemGroup {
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
        .confirmationDialog("Remove “\(removing?.name ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove Connection", role: .destructive) {
                if let removing {
                    do { try Connections.remove(removing.name); model.reload() } catch { model.alert = error.localizedDescription }
                }
            }
        } message: {
            Text("DriveSync forgets this sign-in. Nothing in Google Drive changes.")
        }
    }
}

struct ConnectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = "gdrive"
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var fullAccess = true
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Connect Google Drive").font(.title2.weight(.semibold))
                    Text("Google limits how much one sign-in client can do, so DriveSync uses a client that belongs to you. It's free and takes about five minutes, once.")
                        .foregroundStyle(.secondary)
                    step(1, "Create a Google Cloud project", "Sign in with the Google account whose Drive you'll back up to, and create a project named “DriveSync”.",
                         link: "https://console.cloud.google.com/projectcreate")
                    step(2, "Turn on the Google Drive API", "With the new project selected, click Enable.",
                         link: "https://console.cloud.google.com/apis/library/drive.googleapis.com")
                    step(3, "Set up the consent screen", "Choose Get started, give it a name, pick External, and finish. Then under Audience, click Publish app so your sign-in doesn't expire after 7 days. (Google won't review it; only you use it.)",
                         link: "https://console.cloud.google.com/auth/overview")
                    step(4, "Create a Desktop client", "Choose Create client, set Application type to Desktop app, and create it. Copy the client ID and client secret into the boxes below.",
                         link: "https://console.cloud.google.com/auth/clients/create")

                    Form {
                        TextField("Connection name", text: $name)
                        TextField("Client ID", text: $clientID, prompt: Text("1234-abc.apps.googleusercontent.com"))
                        SecureField("Client secret", text: $clientSecret)
                        Toggle("Let DriveSync see my existing Drive folders", isOn: $fullAccess)
                        Text(fullAccess
                             ? "Full Drive access: back up into folders you already have, and DriveSync recognizes files that are already there."
                             : "Limited access: DriveSync only sees folders and files it made. Choose this for a fresh backup folder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .formStyle(.grouped)
                    .scrollDisabled(true)

                    if working {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Finish signing in in your browser. If Google says the app isn't verified, choose Advanced, then Continue: it's your own client.")
                                .font(.callout)
                        }
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                .padding(22)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Sign In with Google…") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || clientID.isEmpty || clientSecret.isEmpty || name.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 620, height: 720)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, link: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                Link("Open in browser", destination: URL(string: link)!).font(.callout)
            }
        }
    }

    private func connect() {
        working = true
        error = nil
        Task {
            do {
                try await Connections.connect(name: name, clientID: clientID, clientSecret: clientSecret, fullAccess: fullAccess)
                clientSecret = ""
                model.reload()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var config = Connections.defaultRcloneConfig
    @State private var remotes: [String] = []
    @State private var choice = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from rclone").font(.title2.weight(.semibold))
            Text("Use a Google Drive remote you already set up with rclone, including its own client ID. Files it already uploaded show as Same, so nothing is uploaded twice.")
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
                    .disabled(choice.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 520, height: 300)
        .onAppear(perform: load)
    }

    private func load() {
        do {
            remotes = try Connections.importable(from: config)
            choice = remotes.first { name in !model.connections.contains { $0.name == name } } ?? remotes.first ?? ""
            error = nil
        } catch {
            remotes = []
            self.error = error.localizedDescription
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
            try Connections.importRemote(choice, from: config)
            model.reload()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
