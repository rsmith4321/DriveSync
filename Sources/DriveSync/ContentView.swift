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
                                Button("Delete Backup…", role: .destructive) { model.delete(profile) }
                            }
                    }
                    Button {
                        model.newProfile()
                    } label: {
                        Label("New Backup", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Section("DriveSync") {
                    Label {
                        Text("Activity")
                    } icon: {
                        Image(systemName: model.isRunning ? "arrow.triangle.2.circlepath" : "waveform.path.ecg")
                    }
                    .badge(model.isRunning ? Text("Live") : nil)
                    .tag(SidebarItem.activity)
                    Label("Reports", systemImage: "doc.text.magnifyingglass").tag(SidebarItem.reports)
                    Label("Connections", systemImage: "link.icloud").tag(SidebarItem.connections)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            switch model.selection {
            case .profile(let id):
                if let profile = model.profile(id) {
                    ProfileView(profile: profile).id(id)
                } else {
                    ContentUnavailableView("Choose a backup", systemImage: "externaldrive.badge.icloud")
                }
            case .activity:
                ActivityView()
            case .reports:
                ReportsView()
            case .connections, .none:
                ConnectionsView()
            }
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
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "externaldrive.badge.icloud")
        }
    }

    private var subtitle: String {
        if let live = model.liveReport(for: profile.id) {
            if let p = live.liveProgress, p.totalBytes > 0, live.state == .running {
                return "Uploading \(Int((p.fraction ?? 0) * 100))%"
            }
            return live.state.label
        }
        if profile.schedule.enabled { return "Nightly at \(profile.schedule.timeText)" }
        return profile.pairs.isEmpty ? "No folders yet" : "\(profile.pairs.count) folder pair\(profile.pairs.count == 1 ? "" : "s")"
    }
}
