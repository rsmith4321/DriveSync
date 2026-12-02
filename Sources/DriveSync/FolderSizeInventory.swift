import DriveSyncCore
import Foundation
import Observation

struct FolderSizes: Codable, Equatable, Sendable {
    var localBytes: Int64?
    var driveBytes: Int64?
}

struct FolderSizeInventory: Codable, Equatable, Sendable {
    var rows: [UUID: [String: FolderSizes]] = [:]
    var refreshedAt: Date?
    var localMeasuredAt: Date?
    var selectedLocalBytes: Int64?
    var error: String?
    var isRefreshing = false
    var progressMessage: String?

    private enum CodingKeys: String, CodingKey { case rows, refreshedAt, localMeasuredAt, selectedLocalBytes, error }
}

@MainActor @Observable
final class FolderSizeStore {
    private(set) var inventories: [UUID: FolderSizeInventory] = [:]
    private(set) var topLevelFolders: [UUID: [String]] = [:]

    private struct Scope: Codable, Equatable {
        let pairs: [FolderPair]
        let connections: [Connection]
    }

    private struct SavedInventory: Codable {
        let scope: Scope
        let inventory: FolderSizeInventory
    }

    @ObservationIgnored private var scopes: [UUID: Scope] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var shallowTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var requests: [UUID: UUID] = [:]

    private func cacheURL(_ id: UUID) throws -> URL {
        try Paths.directory("folder-sizes").appendingPathComponent(id.uuidString + ".json")
    }

    func configure(_ profiles: [Profile], connections: [Connection]) {
        let ids = Set(profiles.map(\.id))
        for id in Array(scopes.keys) where !ids.contains(id) {
            cancel(id)
            discardTopLevelFolders(for: id)
            scopes[id] = nil
            inventories[id] = nil
            if let url = try? cacheURL(id) { try? FileManager.default.removeItem(at: url) }
        }
        for profile in profiles {
            let id = profile.id
            let remoteNames = Set(profile.pairs.map { $0.remote.lowercased() })
            let scope = Scope(pairs: profile.pairs, connections: connections.filter { remoteNames.contains($0.name.lowercased()) }.sorted { $0.name < $1.name })
            guard scopes[id] != scope else { continue }
            cancel(id)
            discardTopLevelFolders(for: id)
            scopes[id] = scope
            inventories[id] = nil
            guard let url = try? cacheURL(id), let data = try? Data(contentsOf: url),
                  let saved = try? JSONDecoder().decode(SavedInventory.self, from: data) else { continue }
            if saved.scope == scope {
                inventories[id] = saved.inventory
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func discardTopLevelFolders(for id: UUID) {
        shallowTasks.removeValue(forKey: id)?.cancel()
        for pair in scopes[id]?.pairs ?? [] { topLevelFolders[pair.id] = nil }
    }

    /// Whole-folder backups need only their immediate local directories to draw the dashboard.
    func loadFolderNames(for profile: Profile) {
        let id = profile.id
        let pairs = profile.pairs.filter { $0.includeSubfolders.isEmpty && topLevelFolders[$0.id] == nil }
        guard !pairs.isEmpty, shallowTasks[id] == nil, scopes[id]?.pairs == profile.pairs else { return }
        shallowTasks[id] = Task.detached(priority: .utility) { [weak self] in
            for pair in pairs {
                guard !Task.isCancelled else { return }
                if let names = try? FolderInventory.topLevelFolders(pair, cancelled: { Task.isCancelled }) {
                    await self?.storeFolderNames(names, for: pair, profileID: id)
                }
            }
            await self?.finishedFolderNames(for: id)
        }
    }

    private func storeFolderNames(_ names: [String], for pair: FolderPair, profileID: UUID) {
        guard !Task.isCancelled, scopes[profileID]?.pairs.contains(pair) == true else { return }
        topLevelFolders[pair.id] = names
    }

    private func finishedFolderNames(for id: UUID) {
        if !Task.isCancelled { shallowTasks[id] = nil }
    }

    func cancel(_ id: UUID) {
        requests[id] = nil
        tasks.removeValue(forKey: id)?.cancel()
        inventories[id]?.isRefreshing = false
        inventories[id]?.progressMessage = nil
    }

    func measureIfNeeded(_ profile: Profile) {
        guard inventories[profile.id]?.selectedLocalBytes == nil, inventories[profile.id]?.error == nil else { return }
        refresh(profile, localOnly: true)
    }

    func refresh(_ profile: Profile, localOnly: Bool = false) {
        let id = profile.id
        guard tasks[id] == nil, !profile.pairs.isEmpty, let scope = scopes[id], scope.pairs == profile.pairs else { return }
        let request = UUID()
        requests[id] = request
        var initial = inventories[id] ?? FolderSizeInventory()
        initial.isRefreshing = true
        initial.error = nil
        inventories[id] = initial

        tasks[id] = Task.detached(priority: .utility) { [weak self] in
            var failures: [String] = []
            for onDrive in (localOnly ? [false] : [false, true]) {
                var measurements: [UUID: [String: Int64]] = [:]
                let side = onDrive ? "Google Drive" : "Mac"
                for pair in profile.pairs {
                    guard !Task.isCancelled else { return }
                    await self?.progress("Measuring \(pair.displayName) on \(side)…", id: id, request: request)
                    do {
                        measurements[pair.id] = try FolderInventory.scan(pair, onDrive: onDrive, cancelled: { Task.isCancelled })
                    } catch {
                        guard !Task.isCancelled else { return }
                        failures.append("\(pair.displayName) (\(side)): \(error.localizedDescription)")
                    }
                }
                // Date each side independently. A partial scan cannot replace a complete measurement.
                if measurements.count == profile.pairs.count {
                    await self?.publish(measurements, onDrive: onDrive, id: id, request: request)
                }
            }
            await self?.finish(errors: failures, id: id, request: request)
        }
    }

    private func publish(_ measurements: [UUID: [String: Int64]], onDrive: Bool, id: UUID, request: UUID) {
        guard requests[id] == request, var result = inventories[id] else { return }
        var total: Int64 = 0
        for (pair, sizes) in measurements {
            let previous = result.rows[pair] ?? [:]
            var rows: [String: FolderSizes] = [:]
            for folder in Set(previous.keys).union(sizes.keys) {
                var entry = previous[folder] ?? FolderSizes()
                if onDrive { entry.driveBytes = sizes[folder] }
                else { entry.localBytes = sizes[folder] }
                if entry.localBytes != nil || entry.driveBytes != nil { rows[folder] = entry }
            }
            result.rows[pair] = rows
            if !onDrive { total += sizes.values.reduce(0, +) }
        }
        if onDrive { result.refreshedAt = Date() }
        else {
            result.localMeasuredAt = Date()
            result.selectedLocalBytes = total
        }
        inventories[id] = result
        persist(result, id: id)
    }

    private func progress(_ message: String, id: UUID, request: UUID) {
        guard requests[id] == request else { return }
        inventories[id]?.progressMessage = message
    }

    private func finish(errors: [String], id: UUID, request: UUID) {
        guard requests[id] == request, var result = inventories[id] else { return }
        requests[id] = nil
        tasks[id] = nil
        result.isRefreshing = false
        result.progressMessage = nil
        result.error = errors.isEmpty ? nil : errors.joined(separator: "\n")
        inventories[id] = result
        persist(result, id: id)
    }

    private func persist(_ result: FolderSizeInventory, id: UUID) {
        guard let scope = scopes[id] else { return }
        if let url = try? cacheURL(id), let data = try? JSONEncoder().encode(SavedInventory(scope: scope, inventory: result)) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
