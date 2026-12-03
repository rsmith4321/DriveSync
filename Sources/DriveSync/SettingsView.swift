import AppKit
import DriveSyncCore
import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var cliPath = Scheduler.installedCLI?.path
    @State private var notifications: UNAuthorizationStatus = .notDetermined

    var body: some View {
        Form {
            Section {
                Toggle("Open ShootCal Backup at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in setOpenAtLogin(on) }
            } footer: {
                Text("Nightly backups run without the app open. This only keeps the menu bar status handy.")
                    .foregroundStyle(.secondary)
            }

            Section("Notifications") {
                LabeledContent("Backup results") {
                    switch notifications {
                    case .authorized, .provisional:
                        Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied:
                        Button("Turn On in System Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    default:
                        Button("Allow Notifications") {
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                                Task { await refreshNotifications() }
                            }
                        }
                    }
                }
            }

            Section {
                LabeledContent("shootcal-backup") {
                    if let cliPath {
                        Text(cliPath).foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        Text("Not installed").foregroundStyle(.secondary)
                    }
                }
                Button(cliPath == nil ? "Install Command-Line Tool" : "Reinstall Command-Line Tool") {
                    do { cliPath = try Scheduler.installCLI().path } catch { model.alert = error.localizedDescription }
                }
            } header: {
                Text("Command Line")
            } footer: {
                Text("Run “shootcal-backup help” in Terminal for commands, such as starting a backup at the end of another job.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task { await refreshNotifications() }
    }

    private func refreshNotifications() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = settings.authorizationStatus
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            model.alert = "Couldn't change Open at Login: \(error.localizedDescription)"
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
