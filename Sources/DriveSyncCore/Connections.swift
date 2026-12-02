import Foundation

public struct DesktopOAuthClient: Sendable {
    public let clientID: String
    public let clientSecret: String

    public static func load(from url: URL) throws -> DesktopOAuthClient {
        struct Client: Decodable { let client_id: String; let client_secret: String }
        struct Download: Decodable { let installed: Client }
        guard url.isFileURL,
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw fail("Choose the Desktop app JSON file downloaded from Google Cloud.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: 1_048_577), bytes.count <= 1_048_576,
              let client = try? JSONDecoder().decode(Download.self, from: bytes).installed,
              !client.client_secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              client.client_id.hasSuffix(".apps.googleusercontent.com") else {
            throw fail("Choose a Desktop app OAuth client JSON. Web clients, API keys, and service account files cannot sign in to DriveSync.")
        }
        return DesktopOAuthClient(clientID: client.client_id, clientSecret: client.client_secret)
    }
}

public struct Connection: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var scope: String
    public var addedAt: Date
    public var imported: Bool
    public var id: String { name }

    public var accessDescription: String {
        scope == "drive" ? "Full Drive access" : "Only files DriveSync made"
    }
}

public struct DriveFolder: Hashable, Identifiable, Sendable {
    public var name: String
    public var path: String
    public var id: String { path }
}

/// Google Drive connections. The list of names lives in `connections.json`;
/// each connection's settings and token live in the Keychain and are handed to
/// rclone through environment variables, so they never touch a config file.
public enum Connections {
    static var listURL: URL { get throws { try Paths.directory("settings").appendingPathComponent("connections.json") } }

    static let allowedKeys: Set<String> = [
        "type", "token", "client_id", "client_secret", "scope", "root_folder_id", "team_drive",
        "shared_with_me", "skip_gdocs", "skip_shortcuts", "use_trash", "chunk_size",
        "acknowledge_abuse", "description", "encoding", "export_formats", "import_formats",
    ]

    public static func isValidName(_ name: String) -> Bool {
        (1...60).contains(name.count) && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    public static func all() throws -> [Connection] {
        try JSON.read([Connection].self, at: listURL) ?? []
    }

    static func settings(_ name: String) throws -> [String: String] {
        guard isValidName(name) else { throw fail("“\(name)” is not a valid connection name.") }
        let data = try Keychain.read(name)
        guard let settings = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw fail("The saved settings for “\(name)” are unreadable. Connect it again.")
        }
        return settings
    }

    /// Lets tests stand in a local folder for Google Drive (an rclone "alias" remote).
    public static var testRemotes: [String: [String: String]] = [:]

    /// Environment variables that define the remote for one rclone run.
    static func environment(for name: String) throws -> [String: String] {
        // Tests (including the background worker they start) use a local folder in place of Drive.
        let testFolder = ProcessInfo.processInfo.environment["DRIVESYNC_TEST_REMOTE_\(name.uppercased())"]
        let settings = try testFolder.map { ["type": "alias", "remote": $0] } ?? testRemotes[name] ?? settings(name)
        var env: [String: String] = [:]
        for (key, value) in settings {
            env["RCLONE_CONFIG_\(name.uppercased())_\(key.uppercased())"] = value
        }
        return env
    }

    static func validate(_ settings: [String: String]) throws {
        guard settings["type"] == "drive" else { throw fail("Choose a Google Drive remote.") }
        guard let token = settings["token"]?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: token) as? [String: Any],
              let refresh = json["refresh_token"] as? String, !refresh.isEmpty else {
            throw fail("This remote has no saved Google sign-in. Sign in with rclone first, or use Connect Google Drive.")
        }
        for (key, value) in settings {
            guard allowedKeys.contains(key) else {
                throw fail("This remote uses a setting DriveSync doesn't support (\(key)). Use Connect Google Drive instead.")
            }
            guard !value.contains("\0") else { throw fail("A remote setting has invalid characters.") }
        }
    }

    static func save(_ name: String, settings: [String: String], imported: Bool) throws {
        guard isValidName(name) else { throw fail("Use 1–60 letters, numbers or underscores for the connection name.") }
        try validate(settings)
        let lock = try FileLock.acquire("connections.lock")
        defer { _ = lock }
        var list = try all()
        guard !list.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw fail("A connection named “\(name)” already exists. Choose a new name and select it in the folder pair you want to reconnect.")
        }
        let data = try JSONEncoder().encode(settings)
        try Keychain.write(name, data: data)
        list.append(Connection(name: name, scope: settings["scope"] ?? "drive", addedAt: Date(), imported: imported))
        list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try JSON.write(list, to: listURL)
    }

    public static func remove(_ name: String) throws {
        let profiles = try ProfileStore.all()
        if let used = profiles.first(where: { $0.pairs.contains { $0.remote == name } }) {
            throw fail("The backup “\(used.name)” uses this connection. Remove its folder pairs first.")
        }
        let lock = try FileLock.acquire("connections.lock")
        defer { _ = lock }
        var list = try all()
        list.removeAll { $0.name == name }
        try JSON.write(list, to: listURL)
        Keychain.delete(name)
    }

    // MARK: Import from an existing rclone setup

    public static var defaultRcloneConfig: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/rclone/rclone.conf")
    }

    /// Google Drive remotes in an rclone config file that DriveSync can import.
    public static func importable(from config: URL = defaultRcloneConfig) throws -> [String] {
        try dump(config).filter { $0.value["type"] == "drive" }.keys.filter(isValidName).sorted()
    }

    static func dump(_ config: URL) throws -> [String: [String: String]] {
        let result = try Rclone.capture(["--config", config.path, "--ask-password=false", "config", "dump"])
        guard result.status == 0 else {
            throw fail("DriveSync couldn't read \(config.path). If the rclone config is encrypted, use Connect Google Drive instead.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: [String: Any]] else {
            throw fail("The rclone config file couldn't be read.")
        }
        return object.mapValues { $0.compactMapValues { $0 as? String } }
    }

    /// Copies an existing rclone Google Drive remote (and its own client ID) into DriveSync,
    /// so files already on Drive are recognized and nothing is uploaded again.
    public static func importRemote(_ name: String, from config: URL = defaultRcloneConfig, as newName: String? = nil) throws {
        guard let settings = try dump(config)[name], settings["type"] == "drive" else {
            throw fail("Choose a Google Drive remote from your rclone config.")
        }
        // Importing only some settings can silently point a backup at a different set of files.
        try save(newName ?? name, settings: settings, imported: true)
    }

    // MARK: Sign in with the person's own Google OAuth client

    /// Opens Google sign-in in the browser through `rclone authorize` and saves the token.
    public static func connect(name: String, clientID: String, clientSecret: String, fullAccess: Bool) async throws {
        let name = name.trimmingCharacters(in: .whitespaces)
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidName(name) else { throw fail("Use 1–60 letters, numbers or underscores for the connection name.") }
        guard id.hasSuffix(".apps.googleusercontent.com"), !secret.isEmpty else {
            throw fail("Enter the client ID (it ends in .apps.googleusercontent.com) and client secret of a Desktop app OAuth client.")
        }
        if try all().contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw fail("A connection named “\(name)” already exists.")
        }
        let scope = fullAccess ? "drive" : "drive.file"
        // Secrets go through the environment, never the command line, so `ps` can't see them.
        let env = ["RCLONE_DRIVE_CLIENT_ID": id, "RCLONE_DRIVE_CLIENT_SECRET": secret, "RCLONE_DRIVE_SCOPE": scope]
        let result = try Rclone.capture(["--config", Rclone.emptyConfig, "authorize", "drive"],
                                        environment: env, timeout: 600)
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw fail("Google sign-in didn't finish. Check that the client is a Desktop app with the Google Drive API turned on, then try again.")
        }
        let output = String(decoding: result.stdout, as: UTF8.self)
        guard let token = output.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { $0.hasPrefix("{") && $0.contains("refresh_token") }) else {
            throw fail("Google didn't return a sign-in token. Try again.")
        }
        try save(name, settings: ["type": "drive", "client_id": id, "client_secret": secret, "scope": scope, "token": token],
                 imported: false)
    }

    // MARK: Browsing

    public static func folders(_ name: String, path: String) async throws -> [DriveFolder] {
        if !path.isEmpty, !path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) {
            throw fail("That isn't a valid Drive folder.")
        }
        let env = try environment(for: name)
        let result = try Rclone.capture(["--config", Rclone.emptyConfig, "lsjson", "--use-json-log", "--dirs-only", "--no-modtime", "--no-mimetype",
                                         "--drive-skip-shortcuts", "--retries", "1", "--", "\(name):\(path)"],
                                        environment: env, timeout: 120)
        try Task.checkCancellation()
        guard result.status == 0 else {
            if let limit = LogReader.googleLimitMessage(in: result.stderr) { throw fail(limit) }
            if path.isEmpty {
                throw fail("DriveSync couldn't list your Drive. Check your internet connection, or reconnect “\(name)”.")
            }
            throw fail("DriveSync couldn't open that folder. It may have been moved, or this connection can't see it.")
        }
        struct Entry: Decodable { let Name: String; let Path: String }
        let entries = try JSONDecoder().decode([Entry].self, from: result.stdout)
        return entries.filter { $0.Name.caseInsensitiveCompare(PairRules.reserved) != .orderedSame }
            .map { DriveFolder(name: $0.Name, path: path.isEmpty ? $0.Name : path + "/" + $0.Name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func makeFolder(_ name: String, path: String) async throws {
        guard PairRules.isSafeDrivePath(path) else { throw fail("Enter a valid folder name.") }
        let env = try environment(for: name)
        let result = try Rclone.capture(["--config", Rclone.emptyConfig, "mkdir", "--use-json-log", "--", "\(name):\(path)"],
                                        environment: env, timeout: 60)
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw fail(LogReader.googleLimitMessage(in: result.stderr) ?? "DriveSync couldn't create that folder.")
        }
    }
}
