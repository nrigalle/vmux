import Foundation
import Testing
@testable import CmuxTraceUI

/// What the person reads says "team" and "Startup Hub", never "link".
///
/// The built package shows the catalog's English for every key the catalog holds, whatever the
/// code gives as its default: a text changed in the code alone stays as it was on screen. These
/// tests read the package's own sources and catalog, so they hold for every screen of the
/// package, not only the hub's.
@Suite("Words the person reads")
struct TeamWordsTests {
    /// One text the sources give.
    private struct Use {
        let key: String
        /// The English the code gives as its default.
        let english: String
        /// Where it is written, as "StartupHub.swift:12".
        let place: String
    }

    /// The package's folder, found from this file's own place in it.
    private static let package = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Keys whose text is about another kind of link (a web address, a file's link) and may say
    /// so. None today.
    private static let aboutAnotherLink: Set<String> = []

    /// Every text of the sources with its key. Fails when a text is written in a form this
    /// does not read, so none escapes the checks below.
    private static func uses() throws -> [Use] {
        let sources = package.appendingPathComponent("Sources/CmuxTraceUI", isDirectory: true)
        let text = try NSRegularExpression(pattern: #"String\(\s*localized:\s*"([^"]+)"\s*,\s*defaultValue:\s*"((?:\\.|[^"\\])*)""#)
        var uses: [Use] = []
        var written = 0
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            written += source.components(separatedBy: "String(localized:").count - 1
            let whole = NSRange(source.startIndex..., in: source)
            for match in text.matches(in: source, range: whole) {
                guard let key = Range(match.range(at: 1), in: source), let english = Range(match.range(at: 2), in: source) else { continue }
                let line = source[..<key.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
                uses.append(Use(
                    key: String(source[key]),
                    // The one escape the sources use in a text.
                    english: source[english].replacingOccurrences(of: "\\\"", with: "\""),
                    place: "\(file.lastPathComponent):\(line)"
                ))
            }
        }
        #expect(uses.count == written, "A text is written in a form these tests do not read.")
        return uses
    }

    /// The catalog's English by key, for the keys it holds as one plain text. Texts whose
    /// words change with a count are written another way there, and are left out.
    private static func catalog() throws -> [String: String] {
        let file = package.appendingPathComponent("Sources/CmuxTraceUI/Resources/Localizable.xcstrings")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let strings = root?["strings"] as? [String: [String: Any]] ?? [:]
        var english: [String: String] = [:]
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: [String: Any]]
            let unit = localizations?["en"]?["stringUnit"] as? [String: Any]
            guard let value = unit?["value"] as? String, !value.contains("%#@") else { continue }
            english[key] = value
        }
        return english
    }

    /// Whether a text speaks of a link, as a word of its own: "link", "links", "linked".
    private static func saysLink(_ text: String) -> Bool {
        text.range(of: #"\blink(s|ed|ing)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    @Test func oneKeyHasOneEnglishTextInTheCode() throws {
        var texts: [String: Set<String>] = [:]
        for use in try Self.uses() {
            texts[use.key, default: []].insert(use.english)
        }
        let split = texts.filter { $0.value.count > 1 }.map { "\($0.key): \($0.value.sorted())" }.sorted()
        #expect(split.isEmpty, "\(split.joined(separator: "\n"))")
    }

    @Test func theBuiltPackageSaysTeam() throws {
        // The English strings as the package was built with them: what the app shows.
        let path = try #require(Bundle.module.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        let expected = [
            "trace.link.title": "Start a team",
            "trace.link.create": "Start team",
            "trace.link.menu": "Start a team…",
            "trace.link.end": "End team",
            "trace.link.endTitle": "End this team?",
            "trace.link.header": "Team"
        ]
        for (key, words) in expected {
            #expect(english.localizedString(forKey: key, value: nil, table: nil) == words, "\(key)")
        }
    }
    @Test func theCatalogsEnglishIsTheCodesForEveryKeyBothHold() throws {
        let catalog = try Self.catalog()
        // On screen the catalog wins: where the two differ, the code's words are never read.
        let differing = try Self.uses().compactMap { use -> String? in
            guard let shown = catalog[use.key], shown != use.english else { return nil }
            return "\(use.key) (\(use.place)): the code says “\(use.english)”, the catalog “\(shown)”"
        }
        #expect(differing.isEmpty, "\(differing.joined(separator: "\n"))")
    }


    @Test func nothingThePersonReadsSaysLink() throws {
        let catalog = try Self.catalog()
        var found: [String] = []
        for use in try Self.uses() where !Self.aboutAnotherLink.contains(use.key) {
            // What the code gives, and what the catalog shows in its place when it has the key.
            for text in [use.english, catalog[use.key]].compactMap({ $0 }) where Self.saysLink(text) {
                found.append("\(use.key) (\(use.place)): “\(text)”")
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }


}
