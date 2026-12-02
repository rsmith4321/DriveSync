import Foundation
import Testing
@testable import DriveSyncCore

extension EngineTests {
    private func savedNamespacePair(remote: String, destination: String) throws -> FolderPair {
        FolderPair(name: remote, source: source.path, remote: remote, destination: destination,
                   sourceIdentity: try SourceCheck.identify(source.path), mode: .mirror)
    }

    private func saveLegacyNamespaceProfile(_ profile: Profile) throws {
        try JSON.write(profile, to: ProfileStore.url(profile.id))
    }

    @Test func sameDriveWithTwoConnectionNamesCannotMirrorAcrossEitherProfile() throws {
        Connections.testRemotes["anotherlabel"] = ["type": "alias", "remote": drive.path]
        let first = try savedNamespacePair(remote: "testdrive", destination: "Archive")
        let second = try savedNamespacePair(remote: "anotherlabel", destination: "Archive/Photos")
        let firstProfile = Profile(name: "First backup", pairs: [first])
        let secondProfile = Profile(name: "Second backup", pairs: [second])
        try saveLegacyNamespaceProfile(firstProfile)

        #expect(throws: DriveSyncError.self) { try ProfileStore.save(secondProfile) }
        try saveLegacyNamespaceProfile(secondProfile)
        let protected = drive.appendingPathComponent("Archive/Photos/only-on-drive.jpg")
        try Data("untouched".utf8).write(to: protected)
        let report = try RunStore.runNow(secondProfile)
        #expect(report.state == .failed)
        #expect(report.message?.contains("overlaps") == true)
        #expect(try String(contentsOf: protected, encoding: .utf8) == "untouched")
    }

    @Test func distinctAliasRootsAndDisjointDestinationsRemainUsable() throws {
        let independentDrive = root.appendingPathComponent("Independent Drive")
        try FileManager.default.createDirectory(at: independentDrive, withIntermediateDirectories: true)
        Connections.testRemotes["independent"] = ["type": "alias", "remote": independentDrive.path]
        Connections.testRemotes["same_drive"] = ["type": "alias", "remote": drive.path]
        let first = try savedNamespacePair(remote: "testdrive", destination: "Archive")
        let sameNameElsewhere = try savedNamespacePair(remote: "independent", destination: "Archive")
        let otherFolder = try savedNamespacePair(remote: "same_drive", destination: "Other")
        try saveLegacyNamespaceProfile(Profile(name: "First", pairs: [first]))
        try ProfileStore.validateDestinations(Profile(name: "New", pairs: [sameNameElsewhere, otherFolder]))
    }

    @Test func nestedAliasRootsAreResolvedBeforeComparingDifferentFolderPaths() throws {
        Connections.testRemotes["nested_alias"] = ["type": "alias", "remote": drive.appendingPathComponent("Archive").path]
        let first = try savedNamespacePair(remote: "testdrive", destination: "Archive/Photos")
        let second = try savedNamespacePair(remote: "nested_alias", destination: "Photos")
        try saveLegacyNamespaceProfile(Profile(name: "First backup", pairs: [first]))
        #expect(throws: DriveSyncError.self) {
            try ProfileStore.validateDestinations(Profile(name: "Second backup", pairs: [second]))
        }
    }

    @Test func overlappingDrivePathsWithUnknownIdentityCanBeSavedOfflineButCannotRun() throws {
        Connections.testRemotes["share_one"] = ["type": "drive", "shared_with_me": "true", "root_folder_id": "root"]
        Connections.testRemotes["share_two"] = ["type": "drive", "shared_with_me": "true", "root_folder_id": "root"]
        let first = try savedNamespacePair(remote: "share_one", destination: "Archive")
        let second = try savedNamespacePair(remote: "share_two", destination: "Archive/Photos")
        try saveLegacyNamespaceProfile(Profile(name: "Potential overlap", pairs: [first]))
        let profile = Profile(name: "New backup", pairs: [second])
        try ProfileStore.validateDestinations(profile, resolvingUnknown: false)
        let error = #expect(throws: DriveSyncError.self) { try ProfileStore.validateDestinations(profile) }
        #expect(error?.localizedDescription.contains("couldn't verify") == true)
    }

    @Test func sameNamedFolderCanBeUsedOnSeparateKnownSharedDrives() throws {
        Connections.testRemotes["team_one"] = ["type": "drive", "team_drive": "team_drive_ID_one"]
        Connections.testRemotes["team_two"] = ["type": "drive", "team_drive": "team_drive_ID_two"]
        Connections.testRemotes["team_other_label"] = ["type": "drive", "team_drive": "team_drive_ID_one"]
        let first = try savedNamespacePair(remote: "team_one", destination: "Archive")
        let separate = try savedNamespacePair(remote: "team_two", destination: "Archive")
        let sameRoot = try savedNamespacePair(remote: "team_other_label", destination: "Archive")
        try saveLegacyNamespaceProfile(Profile(name: "First backup", pairs: [first]))
        try ProfileStore.validateDestinations(Profile(name: "Separate backup", pairs: [separate]))
        #expect(throws: DriveSyncError.self) {
            try ProfileStore.validateDestinations(Profile(name: "Same drive", pairs: [sameRoot]))
        }
    }
}

struct DriveNamespaceTests {
    @Test func rootIDParserAcceptsOnlyCanonicalIDsFromTheDriveBackend() throws {
        func record(_ id: String, source: String = "drive/drive.go:1476") -> Data {
            Data("""
            {"level":"debug","msg":"'root_folder_id = \(id)' - save this in the config to speed up startup","source":"\(source)"}
            """.utf8)
        }

        let first = try #require(Connections.rootFingerprint(in: record("0Ab-FirstRoot")))
        #expect(first.count == 64)
        #expect(first == Connections.rootFingerprint(in: record("0Ab-FirstRoot")))
        #expect(first != Connections.rootFingerprint(in: record("0Ab-OtherRoot")))
        #expect(Connections.rootFingerprint(in: record("root")) == nil)
        #expect(Connections.rootFingerprint(in: record("0Ab-FirstRoot", source: "local/local.go:5")) == nil)
    }
}
