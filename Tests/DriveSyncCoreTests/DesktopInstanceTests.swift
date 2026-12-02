import Foundation
import Testing
@testable import DriveSync
import DriveSyncCore

@MainActor
struct DesktopInstanceTests {
    @Test func oneDesktopOwnsTheLockUntilItExits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let lockDirectory = root.appendingPathComponent("runtime", isDirectory: true)
        var first: DesktopInstance? = DesktopInstance(lockDirectory: lockDirectory)
        let second = DesktopInstance(lockDirectory: lockDirectory)

        #expect(try first?.claim() == true)
        #expect(try second.claim() == false)

        first = nil
        #expect(try second.claim() == true)
    }

    @Test func backgroundCommandsAreRecognizedBeforeDesktopStartup() {
        for command in ["__worker", "__nightly", "__retry", "__engine-watch", "list", "run", "--help"] {
            #expect(CLI.handles(["DriveSync", command]))
        }
        #expect(!CLI.handles(["DriveSync"]))
    }
}
