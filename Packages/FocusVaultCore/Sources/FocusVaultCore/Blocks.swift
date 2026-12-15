import Foundation

// MARK: - Inline rich text

/// Where an inline link points. Internal page links store the page ID, never the title,
/// so they survive rename and move. `fallbackTitle` is only shown if the target is gone.
public enum LinkTarget: Equatable, Hashable, Codable, Sendable {
    case url(String)
    case page(id: UUID, fallbackTitle: String)
}

public struct TextRun: Equatable, Hashable, Codable, Sendable {
    public var text: String
    public var bold: Bool = false
    public var italic: Bool = false
    public var underline: Bool = false
    public var strikethrough: Bool = false
    public var code: Bool = false
    public var link: LinkTarget? = nil

    public init(_ text: String, bold: Bool = false, italic: Bool = false, underline: Bool = false,
                strikethrough: Bool = false, code: Bool = false, link: LinkTarget? = nil) {
        self.text = text; self.bold = bold; self.italic = italic; self.underline = underline
        self.strikethrough = strikethrough; self.code = code; self.link = link
    }

    func sameStyle(as o: TextRun) -> Bool {
        bold == o.bold && italic == o.italic && underline == o.underline &&
            strikethrough == o.strikethrough && code == o.code && link == o.link
    }

    // Compact JSON: omit false flags.
    enum CodingKeys: String, CodingKey { case t, b, i, u, s, c, l }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .t)
        bold = try c.decodeIfPresent(Bool.self, forKey: .b) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .i) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .u) ?? false
        strikethrough = try c.decodeIfPresent(Bool.self, forKey: .s) ?? false
        code = try c.decodeIfPresent(Bool.self, forKey: .c) ?? false
        link = try c.decodeIfPresent(LinkTarget.self, forKey: .l)
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .t)
        if bold { try c.encode(true, forKey: .b) }
        if italic { try c.encode(true, forKey: .i) }
        if underline { try c.encode(true, forKey: .u) }
        if strikethrough { try c.encode(true, forKey: .s) }
        if code { try c.encode(true, forKey: .c) }
        try c.encodeIfPresent(link, forKey: .l)
    }
}

public struct RichText: Equatable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public var runs: [TextRun]

    public init(runs: [TextRun] = []) { self.runs = RichText.normalize(runs) }
    public init(_ plain: String) { self.init(runs: plain.isEmpty ? [] : [TextRun(plain)]) }
    public init(stringLiteral value: String) { self.init(value) }

    public var plainText: String { runs.map(\.text).joined() }
    public var isEmpty: Bool { plainText.isEmpty }

    public var linkedPageIDs: Set<UUID> {
        Set(runs.compactMap { if case .page(let id, _)? = $0.link { id } else { nil } })
    }

    /// Merges adjacent runs with identical styles and drops empty runs.
    public static func normalize(_ runs: [TextRun]) -> [TextRun] {
        var out: [TextRun] = []
        for r in runs where !r.text.isEmpty {
            if let last = out.last, last.sameStyle(as: r) { out[out.count - 1].text += r.text }
            else { out.append(r) }
        }
        return out
    }

    public func markdown(pageTitle: (UUID) -> String?) -> String {
        runs.map { r in
            var s = r.text
            if r.code { s = "`\(s)`" }
            if r.bold { s = "**\(s)**" }
            if r.italic { s = "*\(s)*" }
            if r.strikethrough { s = "~~\(s)~~" }
            switch r.link {
            case .url(let u)?: s = "[\(s)](\(u))"
            case .page(let id, let fb)?: s = "[[\(pageTitle(id) ?? fb)]]"
            case nil: break
            }
            return s
        }.joined()
    }
}

// MARK: - Blocks

public enum BlockKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case paragraph, heading1, heading2, heading3
    case bulleted, numbered, todo
    case quote, callout, divider
    case code, toggle, table
    case image, file, taskReference

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .paragraph: "Text"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .bulleted: "Bulleted List"
        case .numbered: "Numbered List"
        case .todo: "Checklist"
        case .quote: "Quote"
        case .callout: "Callout"
        case .divider: "Divider"
        case .code: "Code"
        case .toggle: "Collapsible Section"
        case .table: "Table"
        case .image: "Image"
        case .file: "File"
        case .taskReference: "Task"
        }
    }

    public var systemImage: String {
        switch self {
        case .paragraph: "text.alignleft"
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .bulleted: "list.bullet"
        case .numbered: "list.number"
        case .todo: "checklist"
        case .quote: "text.quote"
        case .callout: "lightbulb"
        case .divider: "minus"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .toggle: "chevron.right.circle"
        case .table: "tablecells"
        case .image: "photo"
        case .file: "doc"
        case .taskReference: "checkmark.square"
        }
    }

    /// Blocks whose main content is inline rich text (convertible between each other).
    public var isTextual: Bool {
        switch self {
        case .paragraph, .heading1, .heading2, .heading3, .bulleted, .numbered, .todo, .quote, .callout, .toggle: true
        default: false
        }
    }

    /// Kinds a block of this kind can be converted to without losing content.
    public var convertibleKinds: [BlockKind] {
        if isTextual { return BlockKind.allCases.filter { $0.isTextual && $0 != self } + [.code] }
        if self == .code { return [.paragraph] }
        return []
    }
}

public enum CodeLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case plain, swift, python, c, cpp, javascript, typescript, json, sql, bash, scpi, markdown, html, yaml
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .plain: "Plain Text"
        case .swift: "Swift"
        case .python: "Python"
        case .c: "C"
        case .cpp: "C++"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .json: "JSON"
        case .sql: "SQL"
        case .bash: "Bash"
        case .scpi: "SCPI"
        case .markdown: "Markdown"
        case .html: "HTML"
        case .yaml: "YAML"
        }
    }
}

public struct TableData: Equatable, Hashable, Codable, Sendable {
    public var rows: [[String]]
    public var hasHeaderRow: Bool

    public init(rows: [[String]] = [["", ""], ["", ""]], hasHeaderRow: Bool = true) {
        self.rows = rows
        self.hasHeaderRow = hasHeaderRow
        normalize()
    }

    public var rowCount: Int { rows.count }
    public var columnCount: Int { rows.map(\.count).max() ?? 0 }

    /// Pads every row to the same column count.
    public mutating func normalize() {
        let cols = max(columnCount, 1)
        if rows.isEmpty { rows = [Array(repeating: "", count: cols)] }
        rows = rows.map { $0 + Array(repeating: "", count: cols - $0.count) }
    }

    public mutating func insertRow(at index: Int) {
        rows.insert(Array(repeating: "", count: max(columnCount, 1)), at: min(max(index, 0), rows.count))
    }

    public mutating func removeRow(at index: Int) {
        guard rows.count > 1, rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    public mutating func insertColumn(at index: Int) {
        let i = min(max(index, 0), columnCount)
        for r in rows.indices { rows[r].insert("", at: i) }
    }

    public mutating func removeColumn(at index: Int) {
        guard columnCount > 1, (0..<columnCount).contains(index) else { return }
        for r in rows.indices { rows[r].remove(at: index) }
    }

    public mutating func setCell(row: Int, column: Int, to value: String) {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return }
        rows[row][column] = value
    }

    public var plainText: String { rows.map { $0.joined(separator: " ") }.joined(separator: "\n") }
}

/// Content of one block. A single struct with optional fields keeps JSON stable and makes
/// converting between kinds (e.g. paragraph → checklist) lossless for shared fields.
public struct BlockContent: Equatable, Hashable, Codable, Sendable {
    public var text: RichText = RichText()
    public var isChecked: Bool = false          // todo
    public var isCollapsed: Bool = false        // toggle
    public var calloutSymbol: String? = nil     // callout (SF Symbol name)
    public var code: String? = nil              // code (exact whitespace preserved)
    public var language: CodeLanguage? = nil    // code
    public var table: TableData? = nil          // table
    public var attachmentID: UUID? = nil        // image / file
    public var caption: String? = nil           // image / file
    public var taskID: UUID? = nil              // taskReference

    public init(text: RichText = RichText()) { self.text = text }
}

public struct Block: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var kind: BlockKind
    /// Nesting level (0…6). Blocks following a toggle with a greater indent are its children.
    public var indent: Int
    public var content: BlockContent

    public init(id: UUID = UUID(), kind: BlockKind, indent: Int = 0, content: BlockContent = BlockContent()) {
        self.id = id
        self.kind = kind
        self.indent = min(max(indent, 0), 6)
        self.content = content
        if kind == .table, self.content.table == nil { self.content.table = TableData() }
        if kind == .code { self.content.code = self.content.code ?? ""; self.content.language = self.content.language ?? .plain }
        if kind == .callout, self.content.calloutSymbol == nil { self.content.calloutSymbol = "lightbulb" }
    }

    public static func paragraph(_ text: String = "") -> Block { Block(kind: .paragraph, content: BlockContent(text: RichText(text))) }

    /// Converts to another kind, carrying text across. Code ↔ text conversions move the plain text.
    public func converted(to newKind: BlockKind) -> Block {
        var b = Block(id: id, kind: newKind, indent: indent, content: content)
        if kind == .code, newKind.isTextual {
            b.content.text = RichText(content.code ?? "")
            b.content.code = nil; b.content.language = nil
        } else if kind.isTextual, newKind == .code {
            b.content.code = content.text.plainText
            b.content.language = .plain
            b.content.text = RichText()
        }
        return b
    }

    /// All searchable text in this block.
    public var searchableText: String {
        switch kind {
        case .code: content.code ?? ""
        case .table: content.table?.plainText ?? ""
        case .image, .file: content.caption ?? ""
        case .divider, .taskReference: ""
        default: content.text.plainText
        }
    }

    public var linkedPageIDs: Set<UUID> { content.text.linkedPageIDs }
}

public enum BlockDocument {
    /// IDs of the blocks hidden because an ancestor toggle is collapsed.
    public static func hiddenBlockIDs(in blocks: [Block]) -> Set<UUID> {
        var hidden = Set<UUID>()
        var collapsedIndent: Int? = nil
        for b in blocks {
            if let ci = collapsedIndent {
                if b.indent > ci { hidden.insert(b.id); continue }
                collapsedIndent = nil
            }
            if b.kind == .toggle, b.content.isCollapsed { collapsedIndent = b.indent }
        }
        return hidden
    }

    /// Numbers for numbered-list blocks (restarts after any non-numbered block at the same indent).
    public static func listNumbers(in blocks: [Block]) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        var counters: [Int: Int] = [:]
        for b in blocks {
            if b.kind == .numbered {
                counters = counters.filter { $0.key <= b.indent }
                let n = (counters[b.indent] ?? 0) + 1
                counters[b.indent] = n
                out[b.id] = n
            } else {
                counters = counters.filter { $0.key < b.indent }
            }
        }
        return out
    }

    public static func plainText(_ blocks: [Block]) -> String {
        blocks.map(\.searchableText).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public static func linkedPageIDs(_ blocks: [Block]) -> Set<UUID> {
        blocks.reduce(into: Set<UUID>()) { $0.formUnion($1.linkedPageIDs) }
    }

    public static func taskReferenceIDs(_ blocks: [Block]) -> Set<UUID> {
        Set(blocks.compactMap { $0.kind == .taskReference ? $0.content.taskID : nil })
    }

    public static func attachmentIDs(_ blocks: [Block]) -> Set<UUID> {
        Set(blocks.compactMap(\.content.attachmentID))
    }

    public static func markdown(_ blocks: [Block], pageTitle: (UUID) -> String?, taskTitle: (UUID) -> String?) -> String {
        let numbers = listNumbers(in: blocks)
        return blocks.map { b in
            let pad = String(repeating: "  ", count: b.indent)
            let t = b.content.text.markdown(pageTitle: pageTitle)
            switch b.kind {
            case .paragraph: return pad + t
            case .heading1: return "# " + t
            case .heading2: return "## " + t
            case .heading3: return "### " + t
            case .bulleted: return pad + "- " + t
            case .numbered: return pad + "\(numbers[b.id] ?? 1). " + t
            case .todo: return pad + (b.content.isChecked ? "- [x] " : "- [ ] ") + t
            case .quote, .callout: return pad + "> " + t
            case .toggle: return pad + "▸ " + t
            case .divider: return "---"
            case .code:
                let lang = b.content.language == .plain ? "" : (b.content.language?.rawValue ?? "")
                return "```\(lang)\n\(b.content.code ?? "")\n```"
            case .table:
                guard let table = b.content.table, !table.rows.isEmpty else { return "" }
                let esc = { (s: String) in s.replacingOccurrences(of: "|", with: "\\|") }
                var lines = table.rows.map { "| " + $0.map(esc).joined(separator: " | ") + " |" }
                lines.insert("|" + String(repeating: " --- |", count: table.columnCount), at: 1)
                return lines.joined(separator: "\n")
            case .image: return "![\(b.content.caption ?? "")](attachment)"
            case .file: return "[File: \(b.content.caption ?? "attachment")]"
            case .taskReference:
                return "- Task: " + (b.content.taskID.flatMap(taskTitle) ?? "(missing task)")
            }
        }.joined(separator: "\n\n")
    }
}
