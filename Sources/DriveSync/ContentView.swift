import DriveSyncCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section("Backups") {
                    ForEach(model.profiles) { profile in
                        ProfileSidebarRow(profile: profile)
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
            case .profile(let id):
                if let profile = model.profile(id) {
                    ProfileView(profile: profile).id(id)
                } else {
                    ContentUnavailableView("Choose a Backup", systemImage: "externaldrive.badge.icloud")
                }
            case .activity:
                ActivityView()
            case .reports:
                ReportsView()
            case .connections, .none:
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
                .foregroundStyle(iconColor)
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

    private var iconColor: Color {
        switch live?.state {
        case .running, .pending: .accentColor
        case .paused, .quota: .orange
        default: .secondary
        }
    }

    private var subtitle: String {
        if let live {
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
