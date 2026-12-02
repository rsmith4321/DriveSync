import AppKit
import DriveSyncCore
import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let report = model.status {
                if report.state.isActive || report.state == .quota {
                    LiveProgressCard(report: report, compact: true)
                } else {
                    HStack(alignment: .top) {
                        Image(systemName: symbol(report.state)).foregroundStyle(color(report.state))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.headline).fontWeight(.semibold)
                            Text("\(report.profileName) · \(report.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("\(Format.count(report.uploadedFiles)) files uploaded (\(Format.bytes(report.uploadedBytes)))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Text("No backups have run yet.").foregroundStyle(.secondary)
            }
            let scheduled = model.profiles.filter(\.schedule.enabled)
            if !scheduled.isEmpty {
                Divider()
                ForEach(scheduled) { profile in
                    Label("\(profile.name): nightly at \(profile.schedule.timeText)", systemImage: "moon.stars")
                        .font(.callout)
                }
            }
            Divider()
            HStack {
                Button("Open DriveSync") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("Uploads keep running after you quit.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 400)
    }
}
