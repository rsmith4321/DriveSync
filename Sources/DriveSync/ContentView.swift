import DriveSyncCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section {
                    Label("Backups", systemImage: "rectangle.grid.1x2")
                        .tag(SidebarItem.backups)
                    ForEach(model.profiles) { profile in
                        ProfileSidebarRow(profile: profile)
                            .padding(.leading, 8)
                            .tag(SidebarItem.profile(profile.id))
                            .contextMenu {
                                Button("Delete Backup…", role: .destructive) { model.confirmDelete = profile }
                            }
                    }
                }
                Section("Library") {
                    Label {
                        Text("Activity")
                    } icon: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .badge(model.isRunning ? Text("Live") : nil)
                    .tag(SidebarItem.activity)
                    Label("Reports", systemImage: "list.bullet.clipboard").tag(SidebarItem.reports)
                    Label("Connections", systemImage: "person.crop.circle.badge.checkmark").tag(SidebarItem.connections)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Button {
                        model.newProfile()
                    } label: {
                        Label("New Backup", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Create a backup (⌘N)")
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            switch model.selection {
            case .backups, .none:
                BackupsOverview()
            case .profile(let id):
                if let profile = model.profile(id) {
                    ProfileView(profile: profile).id(id)
                } else {
                    BackupsOverview()
                }
            case .activity:
                ActivityView()
            case .reports:
                ReportsView()
            case .connections:
                ConnectionsView()
            }
        }
        .confirmationDialog("Delete “\(model.confirmDelete?.name ?? "")”?",
                            isPresented: Binding(get: { model.confirmDelete != nil }, set: { if !$0 { model.confirmDelete = nil } })) {
            Button("Delete Backup", role: .destructive) {
                if let profile = model.confirmDelete { model.delete(profile) }
            }
        } message: {
            Text("This removes the backup's settings and schedule. Nothing is deleted from your Mac or Google Drive.")
        }
    }
}

private struct BackupsOverview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.profiles.isEmpty {
                ContentUnavailableView {
                    Label("Create a Backup", systemImage: "externaldrive.badge.icloud")
                } description: {
                    Text("Choose folders on this Mac and where to back them up in Google Drive.")
                } actions: {
                    Button("New Backup") { model.newProfile() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 0) {
                    if let current = model.status, let live = model.liveReport(for: current.profileID) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(live.profileName).font(.headline)
                                Text(live.state.label).font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                if model.profile(live.profileID) != nil {
                                    Button("Open Backup") { model.openProfile(live.profileID) }
                                }
                            }
                            TransferSummaryView(report: live)
                        }
                        .padding(14)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
                        .padding([.horizontal, .top], 16)
                    }
                    if let profile = model.profiles.first, model.profiles.count == 1, !profile.pairs.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if model.liveReport(for: profile.id) == nil {
                                    HStack {
                                        ProfileSidebarRow(profile: profile)
                                        Spacer()
                                        Button("Open Backup") { model.openProfile(profile.id) }
                                    }
                                    if let previous = model.lastFinishedReport(for: profile.id) {
                                        LastTransferSummaryCard(report: previous)
                                    }
                                }
                                FolderActivityDashboard(profile: profile)
                            }
                            .padding(16)
                        }
                    } else {
                        backupList
                    }
                }
            }
        }
        .navigationTitle("Backups")
    }

    private var backupList: some View {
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
            if let p = live.liveProgress, p.totalBytes > 0, live.state == .running {
                return "Uploading · \(Int((p.fraction ?? 0) * 100))%"
            }
            return live.state.label
        }
        if profile.schedule.enabled { return "Nightly at \(profile.schedule.timeText)" }
        if profile.pairs.isEmpty { return "No folders yet" }
        return profile.pairs.count == 1 ? "1 folder pair" : "\(profile.pairs.count) folder pairs"
    }
}
