import Foundation
import Testing
@testable import DriveSyncCore

struct FolderScopeTests {
    @Test func oldSubfolderSelectionDecodesWithoutChangingItsScope() throws {
        let input = """
        {
          "id": "\(UUID().uuidString)",
          "source": "/Photos",
          "remote": "drive",
          "destination": "Archive",
          "includeSubfolders": ["2019", "Trip [2]"],
          "filters": ["- *.tmp"]
        }
        """
        let pair = try JSONDecoder().decode(FolderPair.self, from: Data(input.utf8))
        #expect(pair.includeSubfolders == ["2019", "Trip [2]"])
        #expect(pair.excludedSubfolders.isEmpty)
        #expect(Engine.filterRules(for: pair).suffix(4) == ["- *.tmp", "+ /2019/**", "+ /Trip \\[2\\]/**", "- *"])
    }

    @Test func wholeFolderExclusionsRoundTripAndOverrideBroadIncludes() throws {
        let path = "2026/Day [2]/Private* folder "
        let original = FolderPair(source: "/Photos", remote: "drive", destination: "Archive",
                                  excludedSubfolders: [path], filters: ["+ *.jpg"])
        let saved = try JSONEncoder().encode(original)
        let pair = try JSONDecoder().decode(FolderPair.self, from: saved)
        #expect(pair == original)
        #expect(pair.includeSubfolders.isEmpty)
        let literal = try Engine.exclusionRule(for: path, folder: true)
        #expect(literal == "- /2026/Day \\[2\\]/Private\\* folder {,/**}")
        #expect(Engine.filterRules(for: pair).suffix(2) == [literal, "+ *.jpg"])
    }

    @Test func olderReadersStillEnforceExclusionsAndCurrentReadersKeepUserFilters() throws {
        struct LegacyReader: Decodable {
            let includeSubfolders: [String]
            let filters: [String]
        }

        let path = "2026/Private [2]"
        let literal = try Engine.exclusionRule(for: path, folder: true)
        let original = FolderPair(source: "/Photos", remote: "drive", destination: "Archive",
                                  includeSubfolders: ["2026"], filters: [literal, "+ *.jpg"])
        var excluded = original
        excluded.excludedSubfolders = [path]
        let legacyOriginal = try JSONDecoder().decode(LegacyReader.self, from: JSONEncoder().encode(original))
        let data = try JSONEncoder().encode(excluded)
        let legacyExcluded = try JSONDecoder().decode(LegacyReader.self, from: data)
        #expect(legacyExcluded.includeSubfolders == legacyOriginal.includeSubfolders)
        #expect(legacyExcluded.filters == [literal] + legacyOriginal.filters)
        #expect(legacyExcluded.filters != legacyOriginal.filters)
        #expect(try JSONDecoder().decode(FolderPair.self, from: data) == excluded)
    }

    @Test(arguments: ["", "/", "/absolute", ".", "..", "Photos/../Private", "Photos//Private",
                      "Photos/", "Photos/\nPrivate", "Photos/\u{2028}Private", "Photos/\0Private"])
    func rejectsUnsafeWholeFolderExclusionPaths(_ path: String) {
        let pair = FolderPair(source: "/Photos", remote: "drive", destination: "Archive", excludedSubfolders: [path])
        #expect(throws: DriveSyncError.self) { try PairRules.validate(pair) }
    }

    @Test func rejectsNULTerminatedSourcePath() {
        let pair = FolderPair(source: "/Photos\0Other", remote: "drive", destination: "Archive")
        #expect(throws: DriveSyncError.self) { try PairRules.validate(pair) }
    }

    @Test func globMetacharactersWithCombiningMarksStayLiteral() throws {
        let rule = try Engine.exclusionRule(for: "Top/\u{0301}Name/[\u{0301}Private", folder: true)
        #expect(rule == "- /Top/\u{0301}Name/\\[\u{0301}Private{,/**}")
    }

    @Test func exclusionChangesInvalidatePreviouslyReviewedMirrorPlan() {
        let original = FolderPair(source: "/Photos", remote: "drive", destination: "Archive", mode: .mirror)
        var updated = original
        updated.excludedSubfolders = ["2026/Unedited", "2025/Raw"]
        let reviewed = Engine.digest(pair: original, removals: [])
        let updatedDigest = Engine.digest(pair: updated, removals: [])
        #expect(reviewed != updatedDigest)
        updated.excludedSubfolders.reverse()
        #expect(Engine.digest(pair: updated, removals: []) == updatedDigest)
        #expect(updated != original)
    }
}

extension EngineTests {
    @Test func mirrorKeepsExcludedFolderWithDifferentUnicodeSpellingOnDrive() throws {
        let (profile, original) = try makePair()
        var pair = original
        let macFolder = "Shoots/Cafe\u{0301}/Re\u{0301}sume\u{0301}"
        let driveFolder = "Shoots/Café/Re\u{0301}sumé"
        pair.excludedSubfolders = [macFolder]
        let destination = drive.appendingPathComponent("Archive/Photos")
        try write("local private file", macFolder + "/new.jpg", in: source)
        try write("private archive file", driveFolder + "/old.jpg", in: destination)
        try write("included", "keep.jpg", in: source)
        let preview = try Engine.compare(pair, profile: profile, mode: .mirror)
        #expect(preview.removals.isEmpty)
        #expect(preview.tallies.upload.files == 1)

        let outcome = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: preview.removalDigest,
                                     deadline: nil, control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.removedFiles == 0)
        #expect(outcome.uploadedFiles == 1)
        #expect(try String(contentsOf: destination.appendingPathComponent(driveFolder + "/old.jpg"), encoding: .utf8) == "private archive file")
    }
}
