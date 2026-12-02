import Darwin
import Foundation
import Testing

// A release SwiftPM test bundle has no app Resources directory. Exercise the pinned engine in Vendor.
private let configureTestEngine: Void = {
    var package = URL(fileURLWithPath: #filePath)
    for _ in 0..<3 { package.deleteLastPathComponent() }
    setenv("DRIVESYNC_RCLONE", package.appendingPathComponent("Vendor/rclone").path, 0)
}()

func useBundledTestEngine() { _ = configureTestEngine }

func builtDriveSyncExecutable() throws -> URL {
    let environment = ProcessInfo.processInfo.environment
    if let configured = environment["DRIVESYNC_TEST_EXECUTABLE"] {
        let path = URL(fileURLWithPath: configured)
        try #require(FileManager.default.isExecutableFile(atPath: path.path))
        return path
    }

    // SwiftPM builds the executable beside the test bundle in debug and release.
    // Under Swift Testing the main executable can be Xcode's test host.
    // Resolve a code address in our test image to find the actual build directory.
    let marker: @convention(c) () -> Void = {}
    var image = Dl_info()
    if dladdr(unsafeBitCast(marker, to: UnsafeRawPointer.self), &image) != 0, let path = image.dli_fname {
        var directory = URL(fileURLWithPath: String(cString: path)).deletingLastPathComponent()
        while !directory.path.isEmpty && directory.path != "/" {
            if directory.pathExtension == "xctest" {
                directory.deleteLastPathComponent()
                break
            }
            directory.deleteLastPathComponent()
        }
        let candidate = directory.appendingPathComponent("DriveSync")
        if FileManager.default.isExecutableFile(atPath: candidate.path),
           (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { return candidate }
    }
    throw DriveSyncTestError.missingBuiltApp
}

private enum DriveSyncTestError: LocalizedError {
    case missingBuiltApp

    var errorDescription: String? { "Build DriveSync alongside the test bundle, or set DRIVESYNC_TEST_EXECUTABLE." }
}
