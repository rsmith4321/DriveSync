import AppKit
import CryptoKit
import DriveSyncCore
import SwiftUI

@MainActor
final class DesktopInstance: NSObject {
    static let shared = DesktopInstance(lockDirectory: productionLockDirectory)

    // The visible app belongs to the macOS user, even when a copy points at alternate backup settings.
    private static let productionLockDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/\(Brand.supportFolder)/runtime", isDirectory: true)
    private static let reopenNotification = Notification.Name("ShootCalBackupDesktopReopen")

    private let center = DistributedNotificationCenter.default()
    private let lockDirectory: URL
    private let scope: String
    private var lock: FileLock?
    private var openMainWindow: OpenWindowAction?
    private var reopenPending = false

    init(lockDirectory: URL) {
        self.lockDirectory = lockDirectory.standardizedFileURL.resolvingSymlinksInPath()
        scope = SHA256.hash(data: Data(self.lockDirectory.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        super.init()
    }

    deinit { center.removeObserver(self) }

    /// Register before claiming the lock so a concurrent launch can reach the winner during startup.
    func claim() throws -> Bool {
        if lock != nil { return true }
        try FileManager.default.createDirectory(at: lockDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        center.addObserver(self, selector: #selector(receiveReopen(_:)), name: Self.reopenNotification,
                           object: scope, suspensionBehavior: .deliverImmediately)
        do {
            lock = try FileLock.tryAcquire(at: lockDirectory.appendingPathComponent("desktop.lock"))
        } catch {
            center.removeObserver(self, name: Self.reopenNotification, object: scope)
            throw error
        }
        if lock != nil { return true }
        center.removeObserver(self, name: Self.reopenNotification, object: scope)
        center.postNotificationName(Self.reopenNotification, object: scope, userInfo: nil, deliverImmediately: true)
        return false
    }

    func attachMainWindow(_ openWindow: OpenWindowAction) {
        openMainWindow = openWindow
        if reopenPending { _ = reopen() }
    }

    /// Return false during startup so AppKit can still handle the normal reopen event.
    func reopen() -> Bool {
        guard let openMainWindow else {
            reopenPending = true
            return false
        }
        reopenPending = false
        NSApp.unhide(nil)
        openMainWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    @objc nonisolated private func receiveReopen(_ notification: Notification) {
        Task { @MainActor [weak self] in _ = self?.reopen() }
    }
}
