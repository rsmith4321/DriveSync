import DriveSyncCore
import Foundation

if CLI.handles(CommandLine.arguments) {
    exit(CLI.main(CommandLine.arguments))
}
DriveSyncApp.main()
