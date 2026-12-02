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

    deinit {
        timer?.invalidate()
    }

    func reload() {
        do {
            let updatedProfiles = try ProfileStore.all()
            let updatedPairs = Dictionary(updatedProfiles.flatMap(\.pairs).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for pair in profiles.flatMap(\.pairs) where pair != updatedPairs[pair.id] {
                cancelCompare(pair.id)
            }
            profiles = updatedProfiles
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
            if let next, next.id != status?.id || finished {
                for pair in next.pairs { cancelCompare(pair.id) }
            }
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

    func startReviewedMirror(_ profile: Profile, pair: FolderPair, result: CompareResult) {
        do {
            guard let current = try ProfileStore.load(profile.id), current.pairs.contains(pair),
                  case .done(let latest) = compares[pair.id], latest.date == result.date,
                  latest.removalDigest == result.removalDigest, latest.mirrorReady else {
                reload()
                alert = "The folder pair or preview changed. Compare again before running Mirror."
                return
            }
            start(current, mode: .mirror, onlyPair: pair.id, approvals: [pair.id: result.removalDigest])
        } catch {
            alert = error.localizedDescription
        }
    }

    func pause() { perform { try RunStore.pause() } }
    func resume() { perform { try RunStore.resume() } }
    func stop() { perform { try RunStore.cancel() } }
    func cancelRetry(for profileID: UUID) { perform { try RunStore.cancel(profileID: profileID) } }

    private func perform(_ action: () throws -> Void) {
        do { try action(); refreshStatus() } catch { alert = error.localizedDescription }
    }

    // MARK: Compare

    func compare(_ pair: FolderPair, in profile: Profile) {
        guard !isRunning else { return }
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
                    self.compareCancels[id] = nil
                }
            } catch {
                await MainActor.run {
                    guard !box.cancelled else { return }
                    self.compares[id] = .failed(error.localizedDescription)
                    self.compareCancels[id] = nil
                }
            }
        }
    }

    func cancelCompare(_ pairID: UUID) {
        compareCancels.removeValue(forKey: pairID)?.cancelled = true
        compares[pairID] = nil
    }

    func compareAll(_ profile: Profile) {
        for pair in profile.pairs { compare(pair, in: profile) }
    }

    func excludeFromCompare(_ node: CompareNode, pair: FolderPair, profileID: UUID) {
        refreshStatus()
        guard !isRunning else {
            alert = "Wait for the current backup before excluding a file or folder."
            return
        }
        do {
            let rule = try Engine.exclusionRule(for: node.path, folder: node.isFolder)
            guard var current = try ProfileStore.load(profileID),
                  let index = current.pairs.firstIndex(of: pair) else {
                reload()
                alert = "The folder pair changed. Compare again before adding an exclusion."
                return
            }
            if node.isFolder {
                let exclusions = current.pairs[index].excludedSubfolders + [node.path]
                current.pairs[index].excludedSubfolders = Array(Set(exclusions)).sorted()
            } else {
                current.pairs[index].filters.removeAll { $0 == rule }
                current.pairs[index].filters.insert(rule, at: 0)
            }
            if save(current), let saved = profile(profileID),
               let updatedPair = saved.pairs.first(where: { $0.id == pair.id }) {
                compare(updatedPair, in: saved)
            }
        } catch {
            alert = error.localizedDescription
        }
    }

    func isComparing(_ profile: Profile) -> Bool {
        profile.pairs.contains { if case .running = compares[$0.id] { true } else { false } }
    }
}
