import Foundation
import Testing
@testable import DriveSync
@testable import DriveSyncCore

extension EngineTests {
    @Test func compareExclusionsAreLiteralAndProtectBothSidesOfMirror() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = drive.appendingPathComponent("Archive/Photos")
        let selected = "set [A]"
        let fileName = #"literal{{.*}}*?\, test.jpg "#
        let folderName = "folder{{.+}}[x], "
        let selectedFile = "\(selected)/\(fileName)"
        let selectedFolder = "\(selected)/\(folderName)"
        let combining = "\(selected)/star*\u{0301}.jpg"
        let otherLocations = [
            "\(selected)/literal-similar.jpg",
            "\(selected)/folder-more/x.jpg",
            "peer/\(fileName)",
            "peer/\(folderName)/RAW.jpg",
            "\(selected)/star-after\u{0301}.jpg",
        ]
        for path in [selectedFile, selectedFolder + "/RAW.jpg", combining] {
            try write("local revision", path, in: source)
            try write("preserved remote", path, in: target)
        }
        let keptDriveOnly = selectedFolder + "/remote-only.jpg"
        try write("protected Drive-only", keptDriveOnly, in: target)
        for path in otherLocations { try write("must upload", path, in: source) }
        try write("obsolete", "\(selected)/obsolete.jpg", in: target)
        try write("outside included folders", "unselected/ignored.jpg", in: source)

        var (profile, pair) = try makePair([selected, "peer"])
        pair.mode = .mirror
        pair.filters = ["+ /set \\[A\\]/**"]
        let before = try Engine.compare(pair, profile: profile)
        #expect(before.removals.contains(keptDriveOnly))
        for (path, folder) in [(selectedFile, false), (selectedFolder, true), (combining, false)] {
            let rule = try Engine.exclusionRule(for: path, folder: folder)
            #expect(rule == rule.trimmingCharacters(in: .whitespacesAndNewlines))
            pair.filters.insert(rule, at: 0)
        }
        profile.pairs = [pair]
        let preview = try Engine.compare(pair, profile: profile)
        #expect(preview.tallies.new.files == Int64(otherLocations.count))
        #expect(preview.tallies.changed.files == 0)
        #expect(preview.removals == ["\(selected)/obsolete.jpg"])
        let outcome = try Engine.run(pair, profile: profile, mode: .mirror,
                                     approvedDigest: preview.removalDigest, deadline: nil, control: { .run }, progress: { _ in })
        #expect(outcome.state == .complete)
        #expect(outcome.removedFiles == 1)
        for path in [selectedFile, selectedFolder + "/RAW.jpg", combining] {
            #expect(try Data(contentsOf: source.appendingPathComponent(path)) == Data("local revision".utf8))
            #expect(try Data(contentsOf: target.appendingPathComponent(path)) == Data("preserved remote".utf8))
        }
        #expect(try Data(contentsOf: target.appendingPathComponent(keptDriveOnly)) == Data("protected Drive-only".utf8))
        for path in otherLocations {
            #expect(try Data(contentsOf: target.appendingPathComponent(path)) == Data("must upload".utf8))
        }
        #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent("unselected/ignored.jpg").path))
    }

    @Test func excludedFolderAlsoProtectsFileAtTheSamePathOnDrive() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let target = drive.appendingPathComponent("Archive/Photos")
        try write("local", "branch/child.txt", in: source)
        try write("remote file", "branch", in: target)
        try write("new", "new.txt", in: source)
        var (profile, pair) = try makePair()
        pair.mode = .mirror
        pair.filters = [try Engine.exclusionRule(for: "branch", folder: true)]
        profile.pairs = [pair]
        let result = try Engine.run(pair, profile: profile, mode: .mirror, approvedDigest: nil,
                                    deadline: nil, control: { .run }, progress: { _ in })
        #expect(result.state == .complete)
        #expect(try Data(contentsOf: target.appendingPathComponent("branch")) == Data("remote file".utf8))
        #expect(try Data(contentsOf: target.appendingPathComponent("new.txt")) == Data("new".utf8))
    }

    @MainActor
    @Test(arguments: [false, true])
    func excludingCompareRowSavesBeforeIncludesAndRefreshesPreview(isFolder: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let name = isFolder ? "Selected [RAW]" : "Selected [RAW].jpg"
        try write("excluded", isFolder ? name + "/Photo.jpg" : name, in: source)
        try write("remaining", "Keep.jpg", in: source)
        var (profile, pair) = try makePair()
        pair.filters = ["+ /**"]
        profile.pairs = [pair]
        try JSON.write(profile, to: ProfileStore.url(profile.id))
        let model = AppModel()
        let before = try Engine.compare(pair, profile: profile)
        let node = try #require(before.root.children?.first { $0.name == name })
        model.compares[pair.id] = .done(before)

        model.excludeFromCompare(node, pair: pair, profileID: profile.id)
        #expect(model.alert == nil)
        let afterSave = try ProfileStore.load(profile.id)
        #expect(afterSave?.pairs.first?.excludedSubfolders == (isFolder ? [name] : []))
        #expect(afterSave?.pairs.first?.filters == (isFolder ? ["+ /**"] : ["- /Selected \\[RAW\\].jpg", "+ /**"]))
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while case .running = model.compares[pair.id], clock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .done(let refreshed) = model.compares[pair.id] else {
            model.cancelCompare(pair.id)
            Issue.record("Compare did not finish after applying the exclusion.")
            return
        }
        #expect(refreshed.date > before.date)
        #expect(refreshed.root.children?.map(\.name) == ["Keep.jpg"])
    }
}

struct CompareExclusionRuleTests {
    @Test(arguments: ["", "/absolute", "nested//empty", "../parent", "../\u{0301}child", "nested/./path", "a\nb", "abc\0def", "a\u{2028}b"])
    func rejectsPathsThatCannotBeSafelyRepresented(path: String) {
        #expect(throws: DriveSyncError.self) { try Engine.exclusionRule(for: path, folder: false) }
    }
}
