import Foundation
import Testing
@testable import DriveSyncCore

struct GoogleDriveLimitTests {
    @Test(arguments: [
        "Failed to copy: googleapi: Error 403: User Rate Limit Exceeded, userRateLimitExceeded",
        "Failed to copy: googleapi: Error 403: Rate Limit Exceeded, rateLimitExceeded",
        "Failed to sync: googleapi: Error 429: RESOURCE_EXHAUSTED",
        "HTTP error 429: Too Many Requests",
    ])
    func classifiesRequestRateWithoutClaimingAnUploadCap(_ message: String) {
        var log = LogReader()
        log.observe(["level": "error", "msg": message])
        #expect(log.endedRateLimited)
        #expect(log.progress.googleDriveLimit?.kind == .requestRate)
        #expect(log.progress.googleDriveLimit?.description.contains("750") == false)
        #expect(log.errors.isEmpty)
    }

    @Test func rcloneDriveUploadLimitHeuristicSurvivesTheFinalGeneric403() {
        var log = LogReader()
        log.observe([
            "level": "error",
            "msg": "Received upload limit error: googleapi: Error 403: User rate limit exceeded., userRateLimitExceeded",
        ])
        log.observe(["level": "error", "msg": "Fatal error received - not attempting retries"])
        log.observe(["level": "notice", "msg": "Failed to copy: googleapi: Error 403: User rate limit exceeded., userRateLimitExceeded"])
        log.finish()
        #expect(log.endedRateLimited)
        #expect(log.progress.googleDriveLimit?.kind == .uploadLimit)
        #expect(log.progress.googleDriveLimit?.retrying == false)
        #expect(log.progress.googleDriveLimit?.description.contains("750") == false)
    }

    @Test(arguments: [
        "Received upload limit error: googleapi: Error 403: The user's Drive storage quota has been exceeded., storageQuotaExceeded",
        "Received upload limit error: googleapi: Error 403: Google Drive quota exceeded, quotaExceeded",
        "Received Shared Drive file limit error: googleapi: Error 403: Too many files, teamDriveFileLimitExceeded",
        "googleapi: Error 401: Invalid Credentials",
        "googleapi: Error 403: Insufficient permissions, insufficientFilePermissions",
    ])
    func blockingGoogleErrorsRemainSeparateFromThrottling(_ message: String) {
        var log = LogReader()
        log.observe(["level": "error", "msg": message + " sensitive debug content",
                     "object": "sensitive account context"])
        #expect(!log.endedRateLimited)
        #expect(log.progress.googleDriveLimit == nil)
        #expect(log.diagnostic != nil)
        #expect(log.errors.allSatisfy { !$0.contains("sensitive debug content") })
        #expect(log.errors.allSatisfy { !$0.contains("sensitive account context") })
    }

    @Test func detectsLowLevelRetriesAndKeepsTheirTimingAfterProgressContinues() throws {
        var log = LogReader()
        let first = Date(timeIntervalSince1970: 1_600_000_000)
        let last = first.addingTimeInterval(2)
        let retry = [
            "object": "pacer",
            "level": "debug",
            "msg": "low level retry 1/10 (error googleapi: Error 429: Too Many Requests)",
        ]
        log.observe(retry, now: first)
        #expect(log.progress.googleDriveLimit?.retrying == true)
        #expect(!log.endedRateLimited)
        log.observe(retry, now: last)
        log.observe(["stats": ["bytes": 1, "checks": 1]])
        let limit = try #require(log.progress.googleDriveLimit)
        #expect(limit.firstSeenAt == first)
        #expect(limit.lastSeenAt == last)
        #expect(limit.retrying == false)
        #expect(try JSONDecoder().decode(GoogleDriveLimit.self, from: JSONEncoder().encode(limit)) == limit)
    }

    @Test func fileNamesAndOtherPacerErrorsDoNotCreateGoogleRateLimitEvents() {
        var log = LogReader()
        log.observe(["level": "debug", "object": "photo", "msg": "Sync Logger: + Received upload limit error: googleapi: Error 403: userRateLimitExceeded"])
        log.observe(["level": "error", "object": "userRateLimitExceeded - old photo", "msg": "Failed to open local file"])
        log.observe(["level": "error", "msg": "Failed to open local path /Photos/googleapi: Error 429: Too Many Requests"])
        log.observe(["level": "debug", "object": "pacer", "msg": "low level retry 1/10 (error googleapi: Error 503: internalError)"])
        #expect(log.progress.googleDriveLimit == nil)
        #expect(!log.endedRateLimited)
    }

    @Test func finalDifferentErrorDoesNotQueueAThrottleRetry() {
        var log = LogReader()
        log.observe(["level": "error", "msg": "googleapi: Error 429: Too Many Requests"])
        log.observe(["level": "notice", "msg": "Failed to sync: permission denied"])
        log.finish()
        #expect(!log.endedRateLimited)
        #expect(log.progress.googleDriveLimit?.kind == .requestRate)
        #expect(log.progress.googleDriveLimit?.retrying == false)
    }

    @Test func capturedReadOnlyErrorsUseTheSameClassification() {
        let stderr = Data("""
        {"level":"critical","msg":"Failed to create file system: googleapi: Error 429: Too Many Requests"}
        """.utf8)
        #expect(LogReader.googleLimitMessage(in: stderr)?.contains("Google Drive") == true)
        #expect(LogReader.googleLimitMessage(in: Data("raw text: googleapi: Error 429".utf8)) == nil)
    }
}
