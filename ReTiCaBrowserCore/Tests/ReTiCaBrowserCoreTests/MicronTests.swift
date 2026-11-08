import Foundation
import Testing
@testable import ReTiCaBrowserCore

struct MicronTests {
    func texts(_ line: MicronLine) -> [String] {
        line.elements.compactMap { if case let .text(s, _, _) = $0 { return s } else { return nil } }
    }

    func styles(_ line: MicronLine) -> [MicronStyle] {
        line.elements.compactMap { if case let .text(_, s, _) = $0 { return s } else { return nil } }
    }

    @Test func plainTextIsOneLine() {
        let doc = MicronParser.parse("Hello world")
        #expect(doc.lines.count == 1)
        #expect(doc.lines[0].kind == .text)
        #expect(texts(doc.lines[0]) == ["Hello world"])
    }

    @Test func emptyLinesAreKept() {
        let doc = MicronParser.parse("a\n\nb")
        #expect(doc.lines.count == 3)
        #expect(doc.lines[1].elements.isEmpty)
    }

    @Test func commentsAreDropped() {
        let doc = MicronParser.parse("#!c=0\n# a comment\nvisible")
        #expect(doc.lines.map(texts) == [["visible"]])
    }

    @Test func headingsSetLevelIndentAndHeadingStyle() {
        let doc = MicronParser.parse(">Top\n>>Sub\ntext under sub\n<reset")
        #expect(doc.lines[0].kind == .heading(level: 1))
        #expect(doc.lines[0].indent == 0)
        #expect(doc.lines[0].background == MicronColor(micron: "bbb"))
        #expect(doc.lines[1].kind == .heading(level: 2))
        #expect(doc.lines[1].indent == 2)
        #expect(doc.lines[2].indent == 2)
        #expect(doc.lines[3].indent == 0)
        #expect(texts(doc.lines[3]) == ["reset"])
        // The heading style doesn't leak into body text.
        #expect(styles(doc.lines[2]) == [MicronStyle()])
    }

    @Test func dividers() {
        let doc = MicronParser.parse("-\n-=")
        #expect(doc.lines[0].kind == .divider("\u{2500}"))
        #expect(doc.lines[1].kind == .divider("="))
    }

    @Test func formattingToggles() {
        let doc = MicronParser.parse("a`!bold`! `*it`* `_u`_")
        let s = styles(doc.lines[0])
        #expect(texts(doc.lines[0]) == ["a", "bold", " ", "it", " ", "u"])
        #expect(s[1].bold && !s[2].bold)
        #expect(s[3].italic && !s[4].italic)
        #expect(s[5].underline)
    }

    @Test func colours() {
        let doc = MicronParser.parse("`Ff00red`f `B0f0bg`b `Fg50grey `FTff8000orange")
        let s = styles(doc.lines[0])
        #expect(s[0].foreground == MicronColor(red: 1, green: 0, blue: 0))
        #expect(s[1].foreground == nil)
        #expect(s[2].background == MicronColor(red: 0, green: 1, blue: 0))
        #expect(s[4].foreground == MicronColor(red: 0.5, green: 0.5, blue: 0.5))
        #expect(s[5].foreground == MicronColor(red: 1, green: 128.0 / 255, blue: 0))
        #expect(texts(doc.lines[0]).last == "orange")
    }

    @Test func doubleBacktickResetsEverything() {
        let doc = MicronParser.parse("`!`Ff00`cx``y")
        let s = styles(doc.lines[0])
        #expect(s[0].bold && s[0].foreground != nil)
        #expect(s[1] == MicronStyle())
        #expect(doc.lines[0].alignment == .left)
    }

    @Test func alignmentPersistsAcrossLines() {
        let doc = MicronParser.parse("`cCentred\nstill centred\n`aback")
        #expect(doc.lines.map(\.alignment) == [.center, .center, .left])
    }

    @Test func linksWithLabelUrlAndFields() {
        let doc = MicronParser.parse("go `[Home`:/page/index.mu] or `[Send`:/page/s.mu`name|*|x=1] or `[abc:/p]")
        #expect(doc.links == [
            MicronLink(target: ":/page/index.mu"),
            MicronLink(target: ":/page/s.mu", fields: ["name", "*", "x=1"]),
            MicronLink(target: "abc:/p"),
        ])
        #expect(texts(doc.lines[0]) == ["go ", "Home", " or ", "Send", " or ", "abc:/p"])
    }

    @Test func escapedBacktickIsLiteral() {
        let doc = MicronParser.parse("a \\`! b")
        #expect(texts(doc.lines[0]) == ["a `! b"])
    }

    @Test func leadingBackslashEscapesLineCommands() {
        let doc = MicronParser.parse("\\>not a heading")
        #expect(doc.lines[0].kind == .text)
        #expect(texts(doc.lines[0]) == [">not a heading"])
    }

    @Test func literalBlocks() {
        let doc = MicronParser.parse("`=\n>raw `!text\n`=\n`!bold")
        #expect(doc.lines[0].kind == .text)
        #expect(texts(doc.lines[0]) == [">raw `!text"])
        #expect(styles(doc.lines[1])[0].bold)
    }

    @Test func textField() {
        let doc = MicronParser.parse("Name: `<16|username`bob>")
        guard case let .field(f) = doc.lines[0].elements[1] else { Issue.record("no field"); return }
        #expect(f.name == "username")
        #expect(f.width == 16)
        #expect(f.initial == "bob")
        #expect(!f.masked)
        #expect(doc.lines[0].hasFormControls)
    }

    @Test func maskedFieldAndBareField() {
        let doc = MicronParser.parse("`<!|pw`>\n`<q`hi>")
        guard case let .field(pw) = doc.lines[0].elements[0], case let .field(q) = doc.lines[1].elements[0]
        else { Issue.record("no fields"); return }
        #expect(pw.masked && pw.name == "pw")
        #expect(q.name == "q" && q.initial == "hi" && q.width == 24)
    }

    @Test func checkboxAndRadio() {
        let doc = MicronParser.parse("`<?|food|pizza|*`Pizza> `<^|size|L`Large>")
        guard case let .checkbox(c) = doc.lines[0].elements[0] else { Issue.record("no checkbox"); return }
        #expect(c == MicronChoice(name: "food", value: "pizza", label: "Pizza", checked: true, style: MicronStyle()))
        guard case let .radio(r) = doc.lines[0].elements[2] else { Issue.record("no radio"); return }
        #expect(r.name == "size" && r.value == "L" && r.label == "Large" && !r.checked)
    }

    @Test func plainTextJoinsStyledRunsAndLinks() {
        let doc = MicronParser.parse("go `!`[Home`:/page/index.mu]`! now\n\nend")
        #expect(doc.plainText == "go Home now\n\nend")
    }

    @Test func plainTextIndentsSectionsAndDrawsDividers() {
        let doc = MicronParser.parse(">>Sub\nbody\n-=")
        #expect(doc.plainText == "  Sub\n  body\n  " + String(repeating: "=", count: 32))
    }

    @Test func plainTextKeepsChoiceLabelsAndDropsFields() {
        let doc = MicronParser.parse("Name: `<16|username`bob>\n`<?|food|pizza`Pizza>")
        #expect(doc.plainText == "Name: \nPizza")
    }

    @Test func headingWithAFieldBecomesText() {
        let doc = MicronParser.parse(">Search `<q`>")
        #expect(doc.lines[0].kind == .text)
    }

    @Test func lineBackgroundIsTheStyleAtLineEnd() {
        let doc = MicronParser.parse("`B00fblue row\nnext")
        #expect(doc.lines[0].background == MicronColor(micron: "00f"))
        // Unclosed background carries to the next line, as in NomadNet.
        #expect(doc.lines[1].background == MicronColor(micron: "00f"))
    }

    @Test func pageHeaderColours() {
        let doc = MicronParser.parse("#!bg=123\n#!fg=abcdef\nx")
        #expect(doc.background == MicronColor(micron: "123"))
        #expect(doc.foreground == MicronColor(micron: "abcdef"))
    }

    @Test func tableMarkersAndPartialsAreSkipped() {
        let doc = MicronParser.parse("`t\na|b\n`t\n`{abc}\nend")
        #expect(doc.lines.map(texts) == [["a|b"], ["end"]])
    }
}
