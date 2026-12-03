import Foundation
import Testing
@testable import DriveSyncCore

struct TransferActivityTests {
    @Test func currentAndCompletedFilesUseRelativePathsAndTopLevelFolder() {
        let id = UUID()
        var log = LogReader(measuresTransfers: true, pairID: id)
        var pair = PairReport(id: id, name: "Photos", source: "/source", destination: "demo:Archive", state: .running)
        let baseline = pair.beginTransferAttempt()
        log.observe(["stats": ["transferring": [
            ["name": "2024/Studio/A [1].jpg", "size": 30, "bytes": 12, "percentage": 40],
            ["name": "cover.jpg", "size": 10],
            ["name": "/private/absolute.txt"],
            ["name": "2024/../path.txt"],
            ["name": "C:\\Users\\secret.txt"],
            ["name": "https://example.com/?token=fictional"],
        ]]])
        pair.recordTransferProgress(log.progress, after: baseline)
        #expect(pair.currentUploads.map(\.name) == ["2024/Studio/A [1].jpg", "cover.jpg"])
        #expect(pair.folderActivity.map(\.folder) == ["", "2024"])

        log.observe(["level": "info", "msg": "Copied (new)", "object": "2024/Studio/A [1].jpg",
                     "size": 30, "time": "2026-12-02T16:00:07.128Z"])
        log.observe(["level": "info", "msg": "Copied (new)", "object": "/private/invalid.txt", "size": 77])
        pair.recordTransferProgress(log.progress, after: baseline)
        #expect(pair.currentUploads.map(\.name) == ["cover.jpg"])
        #expect(pair.recentUploads.map(\.relativePath) == ["2024/Studio/A [1].jpg"])
        #expect(pair.recentUploads.first?.completedAt != nil)
        #expect(pair.recentUploads.first?.pairID == id)
        #expect(pair.folderActivity.first { $0.folder == "2024" }?.completedFiles == 1)
        #expect(pair.folderActivity.first { $0.folder == "2024" }?.completedFilesIsPartial == true)
        pair.state = .quota
        #expect(pair.currentUploads.isEmpty)
        #expect(pair.recentUploads.count == 1)
    }

    @Test func cumulativeStatsAndRetriesKeepTenDistinctSuccessEventsAcrossPairs() throws {
        var first = PairReport(id: UUID(), name: "Photos", source: "/source", destination: "demo:Archive", state: .running)
        var log = LogReader(measuresTransfers: true, pairID: first.id)
        let base = first.beginTransferAttempt()
        for offset in 0..<12 {
            log.observe(["level": "info", "msg": "Copied (replaced existing)", "object": "2024/Repeated.jpg"],
                        now: Date(timeIntervalSince1970: Double(offset)))
        }
        first.recordTransferProgress(log.progress, after: base)
        first.recordTransferProgress(log.progress, after: base)
        #expect(first.recentUploads.count == 10)
        #expect(Set(first.recentUploads.map(\.id)).count == 10)
        #expect(first.recentUploads.allSatisfy { $0.completedAt == nil && $0.size == nil })
        #expect(first.folderActivity.first?.completedFiles == 12)

        let persisted = try JSONEncoder().encode(first)
        first = try JSONDecoder().decode(PairReport.self, from: persisted)
        let retryBase = first.beginTransferAttempt()
        first.recordTransferProgress(TransferProgress(), after: retryBase)
        #expect(first.recentUploads.count == 10)
        var retry = LogReader(measuresTransfers: true, pairID: first.id)
        retry.observe(["level": "info", "msg": "Copied (replaced existing)", "object": "2024/Repeated.jpg", "size": 0],
                      now: Date(timeIntervalSince1970: 13))
        let mixed = retry.progress.adding(TransferProgress())
        first.recordTransferProgress(mixed, after: retryBase)
        #expect(first.recentUploads.first?.size == 0)
        #expect(first.folderActivity.first?.completedFiles == 13)

        var second = PairReport(id: UUID(), name: "Other", source: "/source", destination: "demo:Other", state: .running)
        let secondBase = second.beginTransferAttempt()
        var secondLog = LogReader(measuresTransfers: true, pairID: second.id)
        secondLog.observe(["level": "info", "msg": "Copied (new)", "object": "Standalone.jpg", "size": 3],
                          now: Date(timeIntervalSince1970: 14))
        second.recordTransferProgress(secondLog.progress, after: secondBase)
        let run = RunReport(id: UUID(), profileID: UUID(), profileName: "Test", mode: .update, trigger: .manual,
                            startedAt: Date(), finishedAt: nil, state: .running, message: nil, resumeAt: nil, pairs: [first, second])
        #expect(run.recentUploads.count == 10)
        #expect(run.recentUploads.first?.pairID == second.id)
        #expect(run.recentUploads[1].pairID == first.id)
    }

    @Test func folderCountersHaveABoundedFootprint() {
        let id = UUID()
        var pair = PairReport(id: id, name: "Photos", source: "/source", destination: "demo:Archive", state: .running)
        var log = LogReader(measuresTransfers: true, pairID: id)
        let baseline = pair.beginTransferAttempt()
        for index in 0..<100 {
            log.observe(["level": "info", "msg": "Copied (new)", "object": "Folder \(index)/photo.jpg", "size": 3])
        }
        pair.recordTransferProgress(log.progress, after: baseline)
        #expect(pair.folderActivity.count == 64)
        #expect(pair.folderActivity.allSatisfy { $0.completedFilesIsPartial })
        #expect(pair.recentUploads.first?.relativePath == "Folder 99/photo.jpg")
    }
}
