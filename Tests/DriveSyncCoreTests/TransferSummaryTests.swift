import Foundation
import Testing
@testable import DriveSyncCore

struct TransferSummaryTests {
    @Test func currentStatsSeparateConfirmedBytesFromWireBytesAndRememberTheLastPositiveRate() {
        var log = LogReader(measuresTransfers: true)
        let started = Date(timeIntervalSince1970: 1_000)
        log.observe(["level": "info", "msg": "Copied (new)", "size": 100, "object": "Done.jpg"])
        log.observe(["stats": [
            "bytes": 500, "totalBytes": 1_600, "totalTransfers": 3, "speed": 120,
            "transferring": [["name": "In Flight.jpg", "bytes": 150, "size": 500]],
        ]], now: started)
        #expect(log.progress.confirmedUploads == ConfirmedUploads(files: 1, bytes: 100))
        #expect(log.progress.discoveredUploadBytes == 1_350)
        #expect(log.progress.lastRate == TransferRate(bytesPerSecond: 120, measuredAt: started))

        log.observe(["stats": ["bytes": 500, "totalBytes": 500, "speed": 50]], now: started.addingTimeInterval(10))
        log.observe(["stats": ["bytes": 0, "totalBytes": 0, "speed": 0]], now: started.addingTimeInterval(20))
        #expect(log.progress.discoveredUploadBytes == 1_350)
        #expect(log.progress.lastRate == TransferRate(bytesPerSecond: 120, measuredAt: started))
        log.observe(["level": "info", "msg": "Copied (new)", "object": "Unknown Size.jpg"])
        #expect(log.progress.confirmedUploads == ConfirmedUploads(files: 2, bytes: 100, sizesIncomplete: true))
    }

    @Test func compareAndMaintenanceStatsAreNotRecordedAsUploads() {
        var log = LogReader()
        log.observe(["stats": ["bytes": 500, "totalBytes": 1_600, "totalTransfers": 3, "speed": 120]])
        #expect(log.progress.discoveredUploadBytes == nil)
        #expect(log.progress.lastRate == nil)
        #expect(log.progress.confirmedUploads == nil)
    }

    @Test func partialInventoryRemainsPartialEvenWhenEveryPairHasMeasurements() {
        var active = pair("First")
        var completed = pair("Second")
        var untouched = pair("Third")
        completed.state = .complete
        completed.uploadedFiles = 1
        completed.uploadedBytes = 50
        completed.uploadSizesIncomplete = false
        let base = active.beginTransferAttempt()
        var progress = TransferProgress()
        progress.discoveredUploadBytes = 200
        progress.bytes = 100
        active.recordTransferProgress(progress, after: base)

        let partial = report([active, completed, untouched]).transferSummary
        #expect(partial.totalBytes == 250)
        #expect(partial.totalIsPartial)
        #expect(partial.uploadedBytes == 50)
        #expect(!partial.uploadedBytesIsPartial)

        untouched.discoveredUploadTotalBytes = 400
        let stillPartial = report([active, completed, untouched]).transferSummary
        #expect(stillPartial.totalBytes == 650)
        #expect(stillPartial.totalIsPartial)
        #expect(report([pair("Unknown")]).transferSummary.totalBytes == nil)
    }

    @Test func oldQueuedReportKeepsMeasuredSpeedAndKnownSubtotalAcrossARetry() throws {
        var queued = pair("Photos")
        var oldProgress = TransferProgress()
        oldProgress.speed = 2_063_768.5
        oldProgress.totalBytes = 71_270_942_104
        oldProgress.bytes = 16_510_190
        queued.progress = oldProgress
        queued.uploadedFiles = 1
        queued.uploadedBytes = 0
        let old = report([queued])
        let data = try JSONEncoder().encode(old)
        var decoded = try JSONDecoder().decode(RunReport.self, from: data)
        #expect(decoded.transferSummary.totalBytes == 71_270_942_104)
        #expect(decoded.transferSummary.totalIsPartial)
        #expect(decoded.transferSummary.uploadedBytes == 0)
        #expect(decoded.transferSummary.uploadedBytesIsPartial)
        #expect(decoded.transferSummary.lastRate == TransferRate(bytesPerSecond: 2_063_768.5, measuredAt: nil))

        let base = decoded.pairs[0].beginTransferAttempt()
        decoded.pairs[0].recordTransferProgress(TransferProgress(), after: base)
        #expect(decoded.transferSummary == old.transferSummary)

        let measuredAt = Date(timeIntervalSince1970: 2_000)
        var fresh = TransferProgress()
        fresh.confirmedUploads = ConfirmedUploads(files: 1, bytes: 300)
        fresh.discoveredUploadBytes = 2_500
        fresh.lastRate = TransferRate(bytesPerSecond: 600, measuredAt: measuredAt)
        decoded.pairs[0].recordTransferProgress(fresh, after: base)
        decoded.pairs[0].recordTransferProgress(fresh, after: base)
        #expect(decoded.uploadedFiles == 2)
        #expect(decoded.transferSummary.uploadedBytes == 300)
        #expect(decoded.transferSummary.uploadedBytesIsPartial)
        #expect(decoded.transferSummary.totalBytes == 71_270_942_104)
        #expect(decoded.transferSummary.lastRate == fresh.lastRate)
    }

    @Test func twoMirrorStepsCombineMeasurementsAndRetainTheFirstSpeedAfterAZeroSecondStep() {
        let date = Date(timeIntervalSince1970: 1_000)
        var copy = TransferProgress()
        copy.discoveredUploadBytes = 1_000
        copy.confirmedUploads = ConfirmedUploads(files: 2, bytes: 500)
        copy.lastRate = TransferRate(bytesPerSecond: 250, measuredAt: date)
        let combined = copy.adding(TransferProgress())
        #expect(combined.discoveredUploadBytes == 1_000)
        #expect(combined.confirmedUploads == copy.confirmedUploads)
        #expect(combined.lastRate == copy.lastRate)
    }

    private func pair(_ name: String) -> PairReport {
        PairReport(id: UUID(), name: name, source: "/source", destination: "demo:Archive")
    }

    private func report(_ pairs: [PairReport]) -> RunReport {
        RunReport(id: UUID(), profileID: UUID(), profileName: "Test", mode: .update, trigger: .manual,
                  startedAt: Date(), finishedAt: nil, state: .quota, message: nil, resumeAt: nil, pairs: pairs)
    }
}
