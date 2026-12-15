import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct BlockTests {
    @Test func richTextNormalizesAndRoundTrips() throws {
        let t = RichText(runs: [TextRun("Hel"), TextRun("lo"), TextRun(""), TextRun(" world", bold: true)])
        #expect(t.runs.count == 2)
        #expect(t.plainText == "Hello world")
        let data = try JSONEncoder().encode(t)
        #expect(String(decoding: data, as: UTF8.self).contains("\"b\":true"))
        #expect(!String(decoding: data, as: UTF8.self).contains("\"i\""))   // compact: false flags omitted
        #expect(try JSONDecoder().decode(RichText.self, from: data) == t)
    }

    @Test func pageLinksAreIDBasedAndSurviveRename() {
        let target = UUID()
        let text = RichText(runs: [TextRun("See "), TextRun("Old Title", link: .page(id: target, fallbackTitle: "Old Title"))])
        #expect(text.linkedPageIDs == [target])
        // Markdown export resolves the *current* title by ID.
        #expect(text.markdown(pageTitle: { $0 == target ? "New Title" : nil }) == "See [[New Title]]")
        // Missing target falls back to the stored title.
        #expect(text.markdown(pageTitle: { _ in nil }) == "See [[Old Title]]")
    }

    @Test func conversionKeepsContent() {
        let p = Block(kind: .paragraph, content: BlockContent(text: "print(1)\n  x"))
        let code = p.converted(to: .code)
        #expect(code.content.code == "print(1)\n  x")
        #expect(code.content.language == .plain)
        #expect(code.converted(to: .paragraph).content.text.plainText == "print(1)\n  x")
        let todo = p.converted(to: .todo)
        #expect(todo.id == p.id)
        #expect(todo.content.text == p.content.text)
    }

    @Test func codeWhitespaceIsPreservedExactly() throws {
        var b = Block(kind: .code)
        b.content.code = "def f():\n\treturn  1  \n\n"
        b.content.language = .python
        let decoded = try JSONDecoder().decode(Block.self, from: JSONEncoder().encode(b))
        #expect(decoded.content.code == "def f():\n\treturn  1  \n\n")
    }

    @Test func tableOperations() {
        var t = TableData()
        #expect(t.rowCount == 2 && t.columnCount == 2)
        t.insertColumn(at: 1); t.insertRow(at: 0)
        #expect(t.rowCount == 3 && t.columnCount == 3)
        t.setCell(row: 2, column: 2, to: "x")
        t.removeColumn(at: 0)
        #expect(t.rows[2] == ["", "x"])
        t.removeRow(at: 0); t.removeRow(at: 0); t.removeRow(at: 0)   // never below one row
        #expect(t.rowCount == 1)
        t.setCell(row: 9, column: 9, to: "ignored")
        #expect(TableData(rows: [["a"], ["b", "c"]]).rows == [["a", ""], ["b", "c"]])
    }

    @Test func collapsedToggleHidesChildren() {
        var toggle = Block(kind: .toggle, content: BlockContent(text: "Section"))
        toggle.content.isCollapsed = true
        let child1 = Block(kind: .paragraph, indent: 1)
        let child2 = Block(kind: .bulleted, indent: 2)
        let after = Block(kind: .paragraph, indent: 0)
        #expect(BlockDocument.hiddenBlockIDs(in: [toggle, child1, child2, after]) == [child1.id, child2.id])
    }

    @Test func numberedListRestarts() {
        let a = Block(kind: .numbered), b = Block(kind: .numbered), nested = Block(kind: .numbered, indent: 1)
        let c = Block(kind: .numbered), p = Block.paragraph("x"), d = Block(kind: .numbered)
        let n = BlockDocument.listNumbers(in: [a, b, nested, c, p, d])
        #expect([n[a.id], n[b.id], n[nested.id], n[c.id], n[d.id]] == [1, 2, 1, 3, 1])
    }

    @Test func markdownExport() {
        var todo = Block(kind: .todo, content: BlockContent(text: "Ship")); todo.content.isChecked = true
        var code = Block(kind: .code); code.content.code = "ls"; code.content.language = .bash
        let md = BlockDocument.markdown([Block(kind: .heading1, content: BlockContent(text: "Title")), todo, code],
                                        pageTitle: { _ in nil }, taskTitle: { _ in nil })
        #expect(md == "# Title\n\n- [x] Ship\n\n```bash\nls\n```")
    }
}

@Suite struct WikiLinkTests {
    @Test func activeQueryDetection() {
        let text = "Link to [[Proj"
        let q = WikiLinks.activeQuery(in: text, cursor: (text as NSString).length)
        #expect(q?.query == "Proj")
        #expect(q?.range == NSRange(location: 8, length: 6))
        #expect(WikiLinks.activeQuery(in: "done [[A]] more", cursor: 15) == nil)
        #expect(WikiLinks.activeQuery(in: "[[a\nb", cursor: 5) == nil)
        #expect(WikiLinks.activeQuery(in: "[[", cursor: 2)?.query == "")
    }

    @Test func parsesTitles() {
        #expect(WikiLinks.titles(in: "See [[Alpha]] and [[ Beta ]], not [[]] or [[open") == ["Alpha", "Beta"])
    }

    @Test func ranking() {
        let titles = ["Weekly Review", "Review Notes", "Preview", "Unrelated"]
        #expect(WikiLinks.rank(titles, title: { $0 }, query: "rev") == ["Review Notes", "Weekly Review", "Preview"])
    }

    @Test func linkDiff() {
        let self_ = UUID(), a = UUID(), b = UUID(), c = UUID()
        let blocks = [Block(kind: .paragraph, content: BlockContent(text: RichText(runs: [
            TextRun("a", link: .page(id: a, fallbackTitle: "a")),
            TextRun("b", link: .page(id: b, fallbackTitle: "b")),
            TextRun("me", link: .page(id: self_, fallbackTitle: "me"))
        ])))]
        let d = LinkSync.diff(existingTargets: [b, c], blocks: blocks, selfID: self_)
        #expect(d.toInsert == [a])
        #expect(d.toDelete == [c])
    }

    @Test func targetStates() {
        #expect(LinkTargetState.archived.isNavigable)
        #expect(!LinkTargetState.trashed.isNavigable)
        #expect(LinkTargetState.missing.badge == "Deleted")
    }
}
