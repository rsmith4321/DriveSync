import Testing
@testable import DriveSync

struct GoogleLimitExplanationTests {
    @Test func dailyUploadLimitExplainsSharedUsageAndRetryTiming() {
        let copy = GoogleLimitExplanation(kind: .uploadLimit)
        #expect(copy.summary.contains("750 GB"))
        #expect(copy.summary.contains("per user per day"))
        #expect(copy.summary.contains("My Drive and shared drives"))
        #expect(copy.detail.contains("other apps and devices"))
        #expect(copy.detail.contains("reset time"))
        #expect(copy.detail.contains("DriveSync will try again"))
    }

    @Test func requestThrottleIsSeparateFromDailyUploadLimit() {
        let copy = GoogleLimitExplanation(kind: .requestRate)
        #expect(copy.title.contains("throttled requests"))
        #expect(copy.summary.contains("temporarily"))
        #expect(!copy.summary.contains("750 GB"))
        #expect(copy.detail.contains("scheduled by DriveSync"))
    }
}
