import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

@MainActor
struct DriveFolderListingTests {
    @Test func loadsTheDestinationParentAndCanRetryARealErrorToAnEmptyFolder() async {
        let listing = DriveFolderListing(initialPath: "Backups/2026/Photos")
        let first = listing.request
        #expect(first.path == "Backups/2026")
        #expect(isLoading(listing.phase))

        await listing.load(first, folders: { path in
            #expect(path == first.path)
            throw ListingError.unavailable
        })
        #expect(failure(listing.phase) == ListingError.unavailable.localizedDescription)

        listing.open(first.path)
        let retry = listing.request
        #expect(retry.path == first.path)
        #expect(retry != first)
        #expect(isLoading(listing.phase))

        await listing.load(retry, folders: { _ in [] })
        #expect(loadedPaths(listing.phase) == [])
        #expect(DriveFolderListing(initialPath: "Photos").request.path == "")
        #expect(DriveFolderListing(initialPath: "").request.path == "")
    }

    @Test(arguments: [true, false])
    func cancelledFetchCannotPublishLateSuccessOrError(succeeds: Bool) async throws {
        let listing = DriveFolderListing(initialPath: "")
        let fixture = Responses()
        defer { fixture.cancelOutstanding() }
        let request = listing.request
        let load = Task { await listing.load(request, folders: fixture.read) }
        defer { load.cancel() }

        try await fixture.waitForCount(1)
        load.cancel()
        fixture.respond(to: 0, with: succeeds ? .success([folder("Stale")]) : .failure(ListingError.unavailable))
        await load.value
        #expect(isLoading(listing.phase))

        listing.open(request.path)
        await listing.load(listing.request, folders: { _ in [folder("Current")] })
        #expect(loadedPaths(listing.phase) == ["Current"])
    }

    @Test func olderRequestsCannotReplaceTheLatestResultAfterNavigatingBack() async throws {
        let listing = DriveFolderListing(initialPath: "A/Selected")
        let fixture = Responses()
        defer { fixture.cancelOutstanding() }

        let firstA = listing.request
        let firstLoad = Task { await listing.load(firstA, folders: fixture.read) }
        defer { firstLoad.cancel() }
        try await fixture.waitForCount(1)

        listing.open("B")
        let requestB = listing.request
        let secondLoad = Task { await listing.load(requestB, folders: fixture.read) }
        defer { secondLoad.cancel() }
        try await fixture.waitForCount(2)

        listing.open("A")
        let latestA = listing.request
        let latestLoad = Task { await listing.load(latestA, folders: fixture.read) }
        defer { latestLoad.cancel() }
        try await fixture.waitForCount(3)

        #expect(fixture.paths == ["A", "B", "A"])
        #expect(firstA != latestA)
        fixture.respond(to: 2, with: .success([folder("A/Latest result")]))
        await latestLoad.value
        fixture.respond(to: 1, with: .failure(ListingError.unavailable))
        await secondLoad.value
        fixture.respond(to: 0, with: .success([folder("A/Obsolete result")]))
        await firstLoad.value

        #expect(listing.request == latestA)
        #expect(loadedPaths(listing.phase) == ["A/Latest result"])
    }

    private func folder(_ path: String) -> DriveFolder {
        DriveFolder(name: String(path.split(separator: "/").last ?? ""), path: path)
    }

    private func isLoading(_ phase: DriveFolderListing.Phase) -> Bool {
        if case .loading = phase { return true }
        return false
    }

    private func loadedPaths(_ phase: DriveFolderListing.Phase) -> [String]? {
        if case .loaded(let folders) = phase { return folders.map(\.path) }
        return nil
    }

    private func failure(_ phase: DriveFolderListing.Phase) -> String? {
        if case .failed(let message) = phase { return message }
        return nil
    }
}

private enum ListingError: LocalizedError {
    case unavailable, fixtureTimedOut

    var errorDescription: String? {
        switch self {
        case .unavailable: "Test folder listing is unavailable."
        case .fixtureTimedOut: "The test folder reader did not receive its request."
        }
    }
}

/// Simulates a Drive client whose in-flight request may finish after cancellation.
@MainActor
private final class Responses {
    private(set) var paths: [String] = []
    private var pending: [Int: CheckedContinuation<[DriveFolder], any Error>] = [:]

    func read(_ path: String) async throws -> [DriveFolder] {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            pending[paths.count] = continuation
            paths.append(path)
        }
    }

    func waitForCount(_ count: Int) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while paths.count < count {
            guard clock.now < deadline else { throw ListingError.fixtureTimedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func respond(to number: Int, with result: Result<[DriveFolder], any Error>) {
        pending.removeValue(forKey: number)?.resume(with: result)
    }

    func cancelOutstanding() {
        for continuation in pending.values { continuation.resume(throwing: CancellationError()) }
        pending.removeAll()
    }
}
