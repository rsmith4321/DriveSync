import DriveSyncCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section("Backups") {
                    Button {
                        model.newProfile()
                    } label: {
                        Label {
                            Text("New Backup").fontWeight(.medium)
                        } icon: {
                            Image(systemName: "plus.circle.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Create a separate backup with its own schedule and options (⌘N). To back up another folder on the same schedule, use Add Folder in an existing backup.")
                    ForEach(model.profiles) { profile in
                        ProfileSidebarRow(profile: profile)
                            .tag(SidebarItem.profile(profile.id))
                            .contextMenu {
                                Button("Delete Backup…", role: .destructive) { model.confirmDelete = profile }
                            }
                    }
                }
                Section("Library") {
                    Label("History", systemImage: "clock.arrow.circlepath").tag(SidebarItem.reports)
                    Label("Google Drive", systemImage: "person.crop.circle.badge.checkmark").tag(SidebarItem.connections)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) {
                    // A backup with no Google account yet has nowhere to go: say what comes first.
                    if model.connections.isEmpty, !model.profiles.isEmpty, model.selection != .connections {
                        ConnectFirstBanner { connecting = true }
                    }
                }
        }
        .sheet(isPresented: $connecting) { ConnectSheet() }
        .confirmationDialog("Delete “\(model.confirmDelete?.name ?? "")”?",
                            isPresented: Binding(get: { model.confirmDelete != nil }, set: { if !$0 { model.confirmDelete = nil } })) {
            Button("Delete Backup", role: .destructive) {
                if let profile = model.confirmDelete { model.delete(profile) }
            }
        } message: {
            Text("This removes the backup's settings and schedule. Nothing is deleted from your Mac or Google Drive.")
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .backups, .none:
            if let first = model.profiles.first, model.profiles.count == 1 {
                // One backup: its page is the home page.
                ProfileView(profile: first).id(first.id)
                    .onAppear { model.openProfile(first.id) }
            } else {
                BackupsOverview { connecting = true }
            }
        case .profile(let id):
            if let profile = model.profile(id) {
                ProfileView(profile: profile).id(id)
            } else {
                BackupsOverview { connecting = true }
            }
        case .reports:
            ReportsView()
        case .connections:
            ConnectionsView()
        }
    }
}

/// Above a backup's page while no Google account is connected.
private struct ConnectFirstBanner: View {
    let connect: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "link.icloud").foregroundStyle(Color.accentColor)
            Text("Connect Google Drive before your first backup.").fontWeight(.medium)
            Spacer()
            Button("Connect Google Drive…", action: connect)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// Shown with no backups yet, or to choose between several.
private struct BackupsOverview: View {
    @Environment(AppModel.self) private var model
    let connect: () -> Void

    var body: some View {
        Group {
            if model.profiles.isEmpty, model.connections.isEmpty {
                // Step one: a backup needs a Google account to go to.
                ContentUnavailableView {
                    Label("Connect Google Drive", systemImage: "link.icloud")
                } description: {
                    Text("First, sign in to the Google account your backups go to. Then choose the folders on this Mac to back up.")
                } actions: {
                    Button("Connect Google Drive…", action: connect)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            } else if model.profiles.isEmpty {
                ContentUnavailableView {
                    Label("Create a Backup", systemImage: "externaldrive.badge.icloud")
                } description: {
                    Text("Choose folders on this Mac and where to back them up in Google Drive.")
                } actions: {
                    Button("New Backup") { model.newProfile() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            } else {
                List {
                    ForEach(model.profiles) { profile in
                        Button {
                            model.openProfile(profile.id)
                        } label: {
                            HStack {
                                ProfileSidebarRow(profile: profile)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens this backup")
                        .contextMenu {
                            Button("Delete Backup…", role: .destructive) { model.confirmDelete = profile }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Backups")
    }
}

struct ProfileSidebarRow: View {
    @Environment(AppModel.self) private var model
    let profile: Profile

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon)
                .iconTint(iconTone)
        }
    }

    private var live: RunReport? { model.liveReport(for: profile.id) }

    private var icon: String {
        switch live?.state {
        case .running, .pending: "arrow.triangle.2.circlepath.icloud.fill"
        case .paused, .quota: "pause.circle.fill"
        default: profile.schedule.enabled ? "moon.circle.fill" : "externaldrive.fill.badge.icloud"
        }
    }

    private var iconTone: IconTone? {
        switch live?.state {
        case .running, .pending: .mac
        case .paused, .quota: .warning
        default: profile.pairs.isEmpty ? nil : .drive
        }
    }

    private var subtitle: String {
        if let live {
            if live.state == .quota && live.backupSettingsChanged == true { return "Needs a fresh backup" }
            if live.state == .running, live.uploadComparisonComplete == false { return "Comparing…" }
            if live.state == .running, let overall = model.backupProgress(live) {
                return overall.wholeSelection ? "Uploading · \(Int(overall.fraction * 100))% on Drive" : "Uploading"
            }
            return live.state.label
        }
        if profile.schedule.enabled { return "Nightly at \(profile.schedule.timeText)" }
        if profile.pairs.isEmpty { return "No folders yet" }
        return profile.pairs.count == 1 ? "1 folder" : "\(profile.pairs.count) folders"
    }
}
