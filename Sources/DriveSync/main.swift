import DriveSyncCore
import Foundation

if CLI.handles(CommandLine.arguments) {
    exit(CLI.main(CommandLine.arguments))
}
do {
    let shouldStart = try MainActor.assumeIsolated { try DesktopInstance.shared.claim() }
    guard shouldStart else { exit(EXIT_SUCCESS) }
} catch {
    FileHandle.standardError.write(Data("ShootCal Backup couldn't start the desktop app: \(error.localizedDescription)\n".utf8))
    exit(EXIT_FAILURE)
}
DriveSyncApp.main()
