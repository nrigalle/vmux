import Foundation

// A message read for what agents write to be easy to read (agreed plan, item 57): Markdown
// (headings, bold, italic, code, links, lists, quotes), pipe tables, fenced code and character
// drawings, and LaTeX math. Reading is pure and done once per post (``HubRichText/document(of:id:)``
// keeps the result); drawing is in `HubRichMessageView`. Whatever does not read as one of these
// stays as written, and a message with none of them is drawn as before (``HubRichDocument/isPlain``).

/// A piece of a line of text.
enum HubRichInline: Equatable {
    /// Words, with their Markdown read (bold, italic, links); whitespace and line breaks kept.
    case text(AttributedString)
    /// What stood between two backticks.
    case code(String)
    /// A formula: its LaTeX, and its source as written (with its `$`), shown when it cannot be drawn.
    case math(latex: String, source: String)
}

/// A pipe table: a header row, then rows, each with the header's number of cells.
struct HubRichTable: Equatable {
    /// How a column sets its cells, from the colons of the delimiter row.
    enum Alignment: Equatable {
        case leading, center, trailing
    }

    let header: [[HubRichInline]]
    let alignments: [Alignment]
    let rows: [[[HubRichInline]]]
}

/// A block of a message, in order.
enum HubRichBlock: Equatable {
    case paragraph([HubRichInline])
    /// `#` to `######`.
    case heading(level: Int, [HubRichInline])
    /// A list item: "•" or "3.", how deep it is nested (0 at the top), its text.
    case item(marker: String, depth: Int, [HubRichInline])
    case quote([HubRichInline])
    /// A fenced block or a character drawing: set in a fixed-width face, never wrapped.
    case code(String)
    case table(HubRichTable)
    /// A formula on lines of its own: its LaTeX and its source as written.
    case math(latex: String, source: String)
    /// A line of three or more dashes.
    case rule
}

/// A message as read.
struct HubRichDocument: Equatable {
    let blocks: [HubRichBlock]

    /// Whether the message holds nothing this file reads beyond words and inline code: it is
    /// then drawn exactly as before.
    var isPlain: Bool {
        blocks.allSatisfy { block in
            guard case let .paragraph(inlines) = block else { return false }
            return inlines.allSatisfy { inline in
                switch inline {
                case let .text(words): !HubRichText.isStyled(words)
                case .code: true
                case .math: false
                }
            }
        }
    }
}

enum HubRichText {
    // MARK: Read once

    /// The documents already read, by post id: a post's text never changes, so no long
    /// text is hashed at each look-up. When too many are kept, the older half read goes, never
    /// the ones just drawn. Only the rows in sight ask, so a thread reads what is shown.
    @MainActor private static var documents: [String: HubRichDocument] = [:]
    /// The keys of ``documents``, oldest read first.
    @MainActor private static var documentOrder: [String] = []
    private static let documentsKept = 1_500

    /// A message as read, from the ones already read.
    /// - Parameter id: The post's id, the key it is kept by; nil for a text of no post, kept by
    ///   the text itself.
    @MainActor
    static func document(of text: String, id: String? = nil) -> HubRichDocument {
        let key = id ?? text
        if let known = documents[key] { return known }
        let document = parse(text)
        if documentOrder.count >= documentsKept {
            let gone = documentOrder.prefix(documentsKept / 2)
            for old in gone { documents[old] = nil }
            documentOrder.removeFirst(gone.count)
        }
        documents[key] = document
        documentOrder.append(key)
        return document
    }

    // MARK: Blocks

    /// Reads a message into blocks. Never fails: what reads as nothing else is a paragraph of
    /// its words.
    static func parse(_ text: String) -> HubRichDocument {
        let lines = text.components(separatedBy: "\n")
        var blocks: [HubRichBlock] = []
        var paragraph: [String] = []
        /// Ends the paragraph being gathered.
        func flush() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(inlines(of: paragraph.joined(separator: "\n"))))
            paragraph = []
        }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                index += 1
            } else if let fence = fenced(lines, from: index) {
                flush()
                blocks.append(.code(fence.code))
                index = fence.next
            } else if let math = displayMath(lines, from: index) {
                flush()
                blocks.append(.math(latex: math.latex, source: math.source))
                index = math.next
            } else if let table = table(lines, from: index) {
                flush()
                blocks.append(.table(table.table))
                index = table.next
            } else if let drawing = drawing(lines, from: index) {
                flush()
                blocks.append(.code(drawing.code))
                index = drawing.next
            } else if let heading = heading(trimmed) {
                flush()
                blocks.append(heading)
                index += 1
            } else if isRule(trimmed) {
                flush()
                blocks.append(.rule)
                index += 1
            } else if trimmed.hasPrefix(">") {
                flush()
                var quoted: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quoted.append(String(lines[index].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.quote(inlines(of: quoted.joined(separator: "\n"))))
            } else if let item = listItem(line) {
                flush()
                var words = [item.text]
                index += 1
                // Lines indented under an item, that start nothing of their own, go on with it.
                while index < lines.count, continuesItem(lines, at: index) {
                    words.append(lines[index].trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(.item(marker: item.marker, depth: item.depth, inlines(of: words.joined(separator: "\n"))))
            } else {
                paragraph.append(line)
                index += 1
            }
        }
        flush()
        return HubRichDocument(blocks: blocks)
    }

    /// A fenced block from a line that starts with three backticks or tildes to the next such
    /// line. A fence never closed is no block: its lines stay words.
    private static func fenced(_ lines: [String], from index: Int) -> (code: String, next: Int)? {
        let open = lines[index].trimmingCharacters(in: .whitespaces)
        guard let mark = ["```", "~~~"].first(where: { open.hasPrefix($0) }) else { return nil }
        guard let close = lines[(index + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(mark) }) else { return nil }
        return (lines[(index + 1)..<close].joined(separator: "\n"), close + 1)
    }

    /// A formula on lines of its own, between `$$` and `$$` or `\[` and `\]`, on one line or
    /// several. Never closed, or empty, it is no formula.
    private static func displayMath(_ lines: [String], from index: Int) -> (latex: String, source: String, next: Int)? {
        let first = lines[index].trimmingCharacters(in: .whitespaces)
        for (open, close) in [("$$", "$$"), ("\\[", "\\]")] where first.hasPrefix(open) {
            var gathered: [String] = []
            var at = index
            var rest = String(first.dropFirst(open.count))
            while true {
                if let end = rest.range(of: close, options: .backwards), rest[end.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty {
                    gathered.append(String(rest[..<end.lowerBound]))
                    let latex = gathered.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !latex.isEmpty else { return nil }
                    return (latex, lines[index...at].joined(separator: "\n"), at + 1)
                }
                gathered.append(rest)
                at += 1
                // A formula stops at a blank line: an opening never closed takes nothing with it.
                guard at < lines.count, !lines[at].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                rest = lines[at]
            }
        }
        return nil
    }

    /// A pipe table: a header line, a delimiter line with as many cells (`---`, `:---:`), then
    /// its rows. A header without its delimiter, or with another number of cells, is no table.
    private static func table(_ lines: [String], from index: Int) -> (table: HubRichTable, next: Int)? {
        guard index + 1 < lines.count, lines[index].contains("|") else { return nil }
        let header = cells(of: lines[index])
        let delimiter = cells(of: lines[index + 1])
        guard header.count >= 2 || lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|"), !header.isEmpty, delimiter.count == header.count else { return nil }
        var alignments: [HubRichTable.Alignment] = []
        for cell in delimiter {
            let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            alignments.append(cell.hasPrefix(":") && cell.hasSuffix(":") ? .center : cell.hasSuffix(":") ? .trailing : .leading)
        }
        var rows: [[[HubRichInline]]] = []
        var at = index + 2
        while at < lines.count, lines[at].contains("|"), !lines[at].trimmingCharacters(in: .whitespaces).isEmpty {
            var row = cells(of: lines[at])
            // A short row is filled, a long one cut: the grid keeps the header's columns.
            if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
            rows.append(row.prefix(header.count).map { inlines(of: $0) })
            at += 1
        }
        return (HubRichTable(header: header.map { inlines(of: $0) }, alignments: alignments, rows: rows), at)
    }

    /// The cells of a table line: cut at each `|` that is not escaped and not inside backticks,
    /// trimmed, without the empty ones its outer pipes leave.
    static func cells(of line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for character in line.trimmingCharacters(in: .whitespaces) {
            if escaped {
                // `\|` is a bar in a cell; any other escape is kept for the words' own reading.
                cell += character == "|" ? "|" : "\\" + String(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "`" {
                inCode.toggle()
                cell.append(character)
            } else if character == "|", !inCode {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(character)
            }
        }
        if escaped { cell += "\\" }
        cells.append(cell)
        var trimmed = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if trimmed.first == "" { trimmed.removeFirst() }
        if trimmed.last == "" { trimmed.removeLast() }
        return trimmed
    }

    /// A character drawing nobody fenced: lines in a row drawn with box characters, or a frame
    /// of `+---+` lines with what stands between them.
    private static func drawing(_ lines: [String], from index: Int) -> (code: String, next: Int)? {
        /// Whether a line is drawn with box characters (U+2500 to U+257F).
        func isBoxDrawn(_ line: String) -> Bool {
            line.unicodeScalars.contains { (0x2500...0x257F).contains($0.value) }
        }
        /// Whether a line is a frame's edge: `+----+--+`.
        func isFrameEdge(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.count >= 3 && trimmed.hasPrefix("+") && trimmed.hasSuffix("+") && trimmed.contains("-") && trimmed.allSatisfy { "+-=".contains($0) }
        }
        var at = index
        if isBoxDrawn(lines[index]) {
            while at < lines.count, isBoxDrawn(lines[at]) { at += 1 }
        } else if isFrameEdge(lines[index]) {
            while at < lines.count, isFrameEdge(lines[at]) || lines[at].trimmingCharacters(in: .whitespaces).hasPrefix("|") { at += 1 }
            // One edge alone draws nothing.
            guard at - index >= 2 else { return nil }
        } else {
            return nil
        }
        return (lines[index..<at].joined(separator: "\n"), at)
    }

    /// A heading: one to six `#`, a space, its words.
    private static func heading(_ trimmed: String) -> HubRichBlock? {
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        let words = rest.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return nil }
        return .heading(level: level, inlines(of: words))
    }

    /// Whether a line is three or more dashes, stars or underscores and nothing else.
    private static func isRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3, let first = trimmed.first, "-*_".contains(first) else { return false }
        return trimmed.allSatisfy { $0 == first }
    }

    /// A list item: `-`, `*` or `+`, or a number with `.` or `)`, then a space and its words.
    /// Two spaces of indentation nest it one level, four levels at most.
    private static func listItem(_ line: String) -> (marker: String, depth: Int, text: String)? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        let depth = min(indent / 2, 4)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
            let words = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return words.isEmpty ? nil : ("•", depth, words)
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count <= 4 else { return nil }
        let after = rest.dropFirst(digits.count)
        guard let mark = after.first, mark == "." || mark == ")", after.dropFirst().first == " " else { return nil }
        let words = after.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : (digits + ".", depth, words)
    }

    /// Whether a line goes on with the list item above it: indented, and the start of nothing.
    private static func continuesItem(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix(" ") || line.hasPrefix("\t"), !trimmed.isEmpty else { return false }
        return listItem(line) == nil && fenced(lines, from: index) == nil && table(lines, from: index) == nil
            && displayMath(lines, from: index) == nil && heading(trimmed) == nil && !trimmed.hasPrefix(">")
    }

    // MARK: Inlines

    /// The pieces of a text: code between backticks on one line, formulas, and the words
    /// around them with their Markdown read.
    static func inlines(of text: String) -> [HubRichInline] {
        var result: [HubRichInline] = []
        var rest = Substring(text)
        var words = ""
        /// Ends the words being gathered: formulas are taken out of them, the rest is read.
        func flush() {
            guard !words.isEmpty else { return }
            result += mathAndWords(of: words)
            words = ""
        }
        while let open = rest.firstIndex(of: "`") {
            let afterOpen = rest.index(after: open)
            // A span stays on its line and holds something.
            guard let close = rest[afterOpen...].firstIndex(where: { $0 == "`" || $0 == "\n" }), rest[close] == "`", close > afterOpen else {
                words += rest[...open]
                rest = rest[afterOpen...]
                continue
            }
            words += rest[..<open]
            flush()
            result.append(.code(String(rest[afterOpen..<close])))
            rest = rest[rest.index(after: close)...]
        }
        words += rest
        flush()
        return result
    }

    /// Words cut at their formulas: `\( \)`, `$$ $$` and `$ $` on one line.
    private static func mathAndWords(of text: String) -> [HubRichInline] {
        var result: [HubRichInline] = []
        var words = ""
        var index = text.startIndex
        /// A formula that opens at `index` with `open` and closes with `close` on the same line.
        func formula(_ open: String, _ close: String, isDollar: Bool) -> (latex: String, end: String.Index)? {
            guard text[index...].hasPrefix(open) else { return nil }
            let start = text.index(index, offsetBy: open.count)
            guard start < text.endIndex, let range = text[start...].range(of: close) else { return nil }
            let latex = text[start..<range.lowerBound]
            guard !latex.isEmpty, !latex.contains("\n") else { return nil }
            if isDollar {
                // Money is no formula: "$5 and $10" opens at a digit's side but never closes
                // against a word, and a closing `$` is never followed by a digit.
                guard latex.first?.isWhitespace == false, latex.last?.isWhitespace == false else { return nil }
                if range.upperBound < text.endIndex, text[range.upperBound].isNumber { return nil }
                if latex.last == "\\" { return nil }
            }
            return (String(latex), range.upperBound)
        }
        while index < text.endIndex {
            let character = text[index]
            // An escaped dollar is a dollar.
            if character == "\\", text[index...].hasPrefix("\\$") {
                words += "\\$"
                index = text.index(index, offsetBy: 2)
                continue
            }
            let found = formula("\\(", "\\)", isDollar: false) ?? formula("$$", "$$", isDollar: true) ?? formula("$", "$", isDollar: true)
            if let found {
                if !words.isEmpty { result.append(.text(markdown(words))) }
                words = ""
                result.append(.math(latex: found.latex.trimmingCharacters(in: .whitespaces), source: String(text[index..<found.end])))
                index = found.end
            } else {
                words.append(character)
                index = text.index(after: index)
            }
        }
        if !words.isEmpty { result.append(.text(markdown(words))) }
        return result
    }

    /// Words with their inline Markdown read: bold, italic, strikethrough and links, whitespace
    /// and line breaks kept. Words that do not read stay as written.
    static func markdown(_ words: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        // A star between two letters or digits is a product or a glob ("a*b", "src*test"), never
        // the start of emphasis: it is kept as typed.
        let source = words.replacingOccurrences(of: "(?<=[\\p{L}\\p{N}])\\*(?=[\\p{L}\\p{N}])", with: "\\\\*", options: .regularExpression)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(words)
    }

    /// Whether Markdown changed anything in words: a style, a link, or characters taken away.
    static func isStyled(_ words: AttributedString) -> Bool {
        words.runs.contains { $0.inlinePresentationIntent != nil || $0.link != nil }
    }
}
