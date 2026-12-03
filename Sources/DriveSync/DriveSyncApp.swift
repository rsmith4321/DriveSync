import AppKit
import DriveSyncCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        !DesktopInstance.shared.reopen()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` builds aren't bundled; make them behave like a normal app.
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

struct DriveSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("ShootCal Backup", id: "main") {
            DesktopMainWindow()
                .environment(model)
                .confirmPairSettingsSave(Binding(get: { model.pendingPairSave }, set: { model.pendingPairSave = $0 }))
                .frame(minWidth: 900, minHeight: 560)
                .alert("ShootCal Backup", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                    Button("OK") { model.alert = nil }
                } message: {
                    Text(model.alert ?? "")
                }
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Backup") { model.newProfile() }.keyboardShortcut("n")
            }
        }

        Settings {
            SettingsView().environment(model)
        }

        MenuBarExtra {
            MenuBarView().environment(model)
        } label: {
            Image(systemName: menuBarSymbol)
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarSymbol: String {
        if model.status?.state == .running, model.status?.googleDriveLimit?.retrying == true {
            return "clock.badge.exclamationmark"
        }
        return switch model.status?.state {
        case .running, .pending: "arrow.triangle.2.circlepath.icloud"
        case .paused, .quota: "pause.circle"
        case .failed: "exclamationmark.icloud"
        default: "icloud"
        }
    }
}

private struct DesktopMainWindow: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView()
            .onAppear { DesktopInstance.shared.attachMainWindow(openWindow) }
    }
}
