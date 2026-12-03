import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

struct GoogleLimitExplanationTests {
    @Test func dailyUploadLimitExplainsSharedUsageAndRetryTiming() {
        let copy = GoogleLimitExplanation(kind: .uploadLimit)
        #expect(copy.summary.contains("750 GB"))
        #expect(copy.summary.contains("per user per day"))
        #expect(copy.summary.contains("My Drive and shared drives"))
        #expect(copy.detail.contains("Google Drive for desktop"))
        #expect(copy.detail.contains("other apps, and other devices"))
        #expect(copy.detail.contains("reset time"))
        #expect(copy.detail.contains("ShootCal Backup will try again"))
    }

    @Test func requestThrottleIsSeparateFromDailyUploadLimit() {
        let copy = GoogleLimitExplanation(kind: .requestRate)
        #expect(copy.title.contains("throttled requests"))
        #expect(copy.summary.contains("temporarily"))
        #expect(!copy.summary.contains("750 GB"))
        #expect(copy.detail.contains("scheduled by ShootCal Backup"))
    }

    @Test func quotaRowsDistinguishInterruptedQueuedAndCompletedFolders() {
        let date = Date(timeIntervalSince1970: 2_000)
        let limit = GoogleDriveLimit(kind: .uploadLimit, firstSeenAt: date, lastSeenAt: date, retrying: false)
        let complete = PairReport(id: UUID(), name: "Complete", source: "/complete", destination: "complete", state: .complete)
        var interrupted = PairReport(id: UUID(), name: "Interrupted", source: "/interrupted", destination: "interrupted")
        var progress = TransferProgress()
        progress.googleDriveLimit = limit
        interrupted.progress = progress
        let later = PairReport(id: UUID(), name: "Later", source: "/later", destination: "later")
        var report = RunReport(id: UUID(), profileID: UUID(), profileName: "Test", mode: .update, trigger: .manual,
                               startedAt: date, finishedAt: date, state: .quota, message: nil,
                               resumeAt: date.addingTimeInterval(60), pairs: [complete, interrupted, later],
                               googleDriveLimit: limit)
        #expect(FolderPairRunStatus(pair: complete, in: report).label == "Complete")
        #expect(FolderPairRunStatus(pair: interrupted, in: report).label == "Waiting for Google Drive")
        #expect(FolderPairRunStatus(pair: later, in: report).label == "Queued")

        report.googleDriveLimit = nil
        #expect(FolderPairRunStatus(pair: interrupted, in: report).state == .quota)
        report.resumeAt = nil
        #expect(FolderPairRunStatus(pair: later, in: report).label == "Not started")
    }

    @Test func uploadSummaryUsesSingularAndOmitsAZeroSize() {
        #expect(uploadedFileSummary(1, bytes: 0) == "1 file")
        #expect(uploadedFileSummary(2, bytes: 0) == "2 files")
        #expect(uploadedFileSummary(1, bytes: 1_000).hasPrefix("1 file · "))
    }
}
