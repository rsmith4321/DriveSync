import Foundation

extension Engine {
    /// Builds a rooted filter for a path returned by Compare. A folder exclusion also
    /// covers a file at the same path if the other side has a different item type.
    public static func exclusionRule(for path: String, folder: Bool) throws -> String {
        let scalars = path.unicodeScalars
        let components = scalars.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, components.allSatisfy({
                  let component = String($0)
                  return !component.isEmpty && component != "." && component != ".."
              }),
              !path.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
              }) else {
            throw fail("DriveSync couldn't save this path as an exclusion. Filter paths must be relative and contain no line breaks or control characters.")
        }
        var pattern = escapeGlob(path)
        if folder { return "- /" + pattern + "{,/**}" }
        // Encode trailing whitespace so an edit in Extra Filters preserves the exact name.
        if let last = scalars.last, CharacterSet.whitespaces.contains(last) {
            pattern.unicodeScalars.removeLast()
            pattern += "[\(last)]"
        }
        return "- /" + pattern
    }
}
