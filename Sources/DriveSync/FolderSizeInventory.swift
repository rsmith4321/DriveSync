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
    var error: String?
    var isRefreshing = false
    var progressMessage: String?

    private enum CodingKeys: String, CodingKey { case rows, refreshedAt, error }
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

    func refresh(_ profile: Profile) {
        let id = profile.id
        guard tasks[id] == nil, !profile.pairs.isEmpty, let scope = scopes[id], scope.pairs == profile.pairs else { return }
        let request = UUID()
        requests[id] = request
        var initial = inventories[id] ?? FolderSizeInventory()
        initial.isRefreshing = true
        initial.error = nil
        inventories[id] = initial

        tasks[id] = Task.detached(priority: .utility) { [weak self] in
            var result = FolderSizeInventory()
            var failures: [String] = []
            var measured = false
            for pair in profile.pairs {
                for onDrive in [false, true] {
                    guard !Task.isCancelled else { return }
                    let side = onDrive ? "Google Drive" : "Mac"
                    await self?.progress("Measuring \(pair.displayName) on \(side)…", id: id, request: request)
                    do {
                        let sizes = try FolderInventory.scan(pair, onDrive: onDrive, cancelled: { Task.isCancelled })
                        var rows = result.rows[pair.id] ?? [:]
                        for (folder, bytes) in sizes {
                            if onDrive { rows[folder, default: FolderSizes()].driveBytes = bytes }
                            else { rows[folder, default: FolderSizes()].localBytes = bytes }
                        }
                        result.rows[pair.id] = rows
                        measured = true
                    } catch {
                        guard !Task.isCancelled else { return }
                        failures.append("\(pair.displayName) (\(side)): \(error.localizedDescription)")
                    }
                }
            }
            guard !Task.isCancelled else { return }
            result.refreshedAt = measured ? Date() : nil
            result.error = failures.isEmpty ? nil : failures.joined(separator: "\n")
            await self?.finish(result, id: id, request: request)
        }
    }

    private func progress(_ message: String, id: UUID, request: UUID) {
        guard requests[id] == request else { return }
        inventories[id]?.progressMessage = message
    }

    private func finish(_ result: FolderSizeInventory, id: UUID, request: UUID) {
        guard requests[id] == request, let scope = scopes[id] else { return }
        requests[id] = nil
        tasks[id] = nil
        if result.refreshedAt == nil, var previous = inventories[id], previous.refreshedAt != nil {
            previous.isRefreshing = false
            previous.progressMessage = nil
            previous.error = result.error
            inventories[id] = previous
            return
        }
        inventories[id] = result
        if let url = try? cacheURL(id), let data = try? JSONEncoder().encode(SavedInventory(scope: scope, inventory: result)) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
