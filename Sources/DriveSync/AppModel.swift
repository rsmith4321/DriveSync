import DriveSyncCore
import Foundation
import Observation
import SwiftUI
import UserNotifications

enum SidebarItem: Hashable {
    case profile(UUID)
    case activity
    case reports
    case connections
}

enum CompareState {
    case running(TransferProgress)
    case done(CompareResult)
    case failed(String)
}

final class CancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var cancelled: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@MainActor
@Observable
final class AppModel {
    var profiles: [Profile] = []
    var connections: [Connection] = []
    var status: RunReport?
    var history: [RunReport] = []
    var compares: [UUID: CompareState] = [:]
    var selection: SidebarItem?
    var alert: String?
    var confirmDelete: Profile?

    @ObservationIgnored private var compareCancels: [UUID: CancelBox] = [:]
    @ObservationIgnored private var timer: Timer?

    init() {
        reload()
        if let first = profiles.first { selection = .profile(first.id) } else { selection = .connections }
        refreshStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func reload() {
        do {
            profiles = try ProfileStore.all()
            connections = try Connections.all()
        } catch {
            alert = error.localizedDescription
        }
        history = RunStore.history()
    }

    func refreshStatus() {
        let next = RunStore.status()
        if next != status {
            let finished = status?.state.isActive == true && next?.state.isActive != true
            status = next
            if finished || history.first?.id != next?.id { history = RunStore.history() }
        }
    }

    var isRunning: Bool { status?.state.isActive == true }

    func profile(_ id: UUID) -> Profile? { profiles.first { $0.id == id } }

    func liveReport(for profile: UUID) -> RunReport? {
        guard let status, status.profileID == profile, status.state.isActive || status.state == .quota else { return nil }
        return status
    }

    @discardableResult
    func save(_ profile: Profile) -> Bool {
        do {
            let saved = try ProfileStore.save(profile)
            reload()
            if case .profile = selection {} else { selection = .profile(saved.id) }
            return true
        } catch {
            alert = error.localizedDescription
            return false
        }
    }

    func rename(_ profile: Profile, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != profile.name else { return }
        var copy = profile
        copy.name = trimmed
        save(copy)
    }

    func newProfile() {
        var name = "New Backup"
        var n = 2
        while profiles.contains(where: { $0.name == name }) { name = "New Backup \(n)"; n += 1 }
        let profile = Profile(name: name)
        if save(profile) { selection = .profile(profile.id) }
    }

    func delete(_ profile: Profile) {
        do {
            try ProfileStore.delete(profile.id)
            for pair in profile.pairs { compares[pair.id] = nil }
            reload()
            selection = profiles.first.map { .profile($0.id) } ?? .connections
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Runs

    func start(_ profile: Profile, mode: SyncMode = .update, onlyPair: UUID? = nil, approvals: [UUID: String] = [:]) {
        do {
            try RunStore.start(profile, mode: mode, onlyPair: onlyPair, approvals: approvals)
            refreshStatus()
        } catch {
            alert = error.localizedDescription
        }
    }

    func pause() { perform { try RunStore.pause() } }
    func resume() { perform { try RunStore.resume() } }
    func stop() { perform { try RunStore.cancel() } }

    private func perform(_ action: () throws -> Void) {
        do { try action(); refreshStatus() } catch { alert = error.localizedDescription }
    }

    // MARK: Compare

    func compare(_ pair: FolderPair, in profile: Profile) {
        compareCancels[pair.id]?.cancelled = true
        let box = CancelBox()
        compareCancels[pair.id] = box
        compares[pair.id] = .running(TransferProgress())
        let id = pair.id
        Task.detached(priority: .userInitiated) {
            do {
                let result = try Engine.compare(pair, profile: profile, control: { box.cancelled ? .cancel : .run }) { progress in
                    Task { @MainActor in
                        guard !box.cancelled, case .running = self.compares[id] else { return }
                        self.compares[id] = .running(progress)
                    }
                }
                await MainActor.run {
                    guard !box.cancelled else { return }
                    self.compares[id] = .done(result)
                }
            } catch {
                await MainActor.run {
                    guard !box.cancelled else { return }
                    self.compares[id] = .failed(error.localizedDescription)
                }
            }
        }
    }

    func cancelCompare(_ pairID: UUID) {
        compareCancels[pairID]?.cancelled = true
        compares[pairID] = nil
    }

    func compareAll(_ profile: Profile) {
        for pair in profile.pairs { compare(pair, in: profile) }
    }

    func isComparing(_ profile: Profile) -> Bool {
        profile.pairs.contains { if case .running = compares[$0.id] { true } else { false } }
    }
}
