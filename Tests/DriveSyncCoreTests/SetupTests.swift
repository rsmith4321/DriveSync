import Foundation
import Testing
@testable import DriveSyncCore

struct SetupTests {
    @Test func readsGoogleDesktopDownloadsAndRejectsOtherCredentialTypes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let sample = ["client_id": "fixture.apps.googleusercontent.com", "client_secret": "sample-only"]
        try JSONSerialization.data(withJSONObject: ["installed": sample]).write(to: url)
        let result = try DesktopOAuthClient.load(from: url)
        #expect(result.clientID == sample["client_id"] && result.clientSecret == sample["client_secret"])
        for value: [String: Any] in [["web": sample], ["type": "service_account"], ["installed": ["client_id": sample["client_id"]!]]] {
            try JSONSerialization.data(withJSONObject: value).write(to: url)
            #expect(throws: DriveSyncError.self) { try DesktopOAuthClient.load(from: url) }
        }
    }
}
