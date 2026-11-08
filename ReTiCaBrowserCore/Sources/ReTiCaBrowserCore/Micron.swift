import Foundation

// A port of NomadNet's `MicronParser.py` (markup_to_attrmaps / parse_line / make_output) that
// produces a renderer-agnostic document instead of urwid widgets. Colours follow NomadNet's dark
// theme. Not supported yet: tables (rows render as plain lines), partials, images, collapsible
// sections (rendered as plain headings), anchors.

public struct MicronColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    /// `rgb` (3 hex digits), `gNN` (grayscale percent) or `rrggbb`; nil means "default".
    public init?(micron spec: String) {
        let c = Array(spec)
        func hex(_ ch: Character) -> Double? { ch.hexDigitValue.map(Double.init) }
        switch c.count {
        case 6:
            var v: [Double] = []
            for i in stride(from: 0, to: 6, by: 2) {
                guard let hi = hex(c[i]), let lo = hex(c[i + 1]) else { return nil }
                v.append((hi * 16 + lo) / 255)
            }
            self.init(red: v[0], green: v[1], blue: v[2])
        case 3 where c[0] == "g":
            guard let tens = c[1].wholeNumberValue, let ones = c[2].wholeNumberValue else { return nil }
            let level = Double(tens * 10 + ones) / 100
            self.init(red: level, green: level, blue: level)
        case 3:
            guard let r = hex(c[0]), let g = hex(c[1]), let b = hex(c[2]) else { return nil }
            self.init(red: r / 15, green: g / 15, blue: b / 15)
        default:
            return nil
        }
    }
}

public struct MicronStyle: Equatable, Hashable, Sendable {
    /// nil = the page default.
    public var foreground: MicronColor?
    public var background: MicronColor?
    public var bold = false
    public var italic = false
    public var underline = false

    public init(foreground: MicronColor? = nil, background: MicronColor? = nil,
                bold: Bool = false, italic: Bool = false, underline: Bool = false) {
        self.foreground = foreground; self.background = background
        self.bold = bold; self.italic = italic; self.underline = underline
    }

    /// NomadNet's dark-theme heading styles (STYLES_DARK).
    static func heading(_ level: Int) -> MicronStyle {
        switch level {
        case 1:  MicronStyle(foreground: MicronColor(micron: "222"), background: MicronColor(micron: "bbb"))
        case 2:  MicronStyle(foreground: MicronColor(micron: "111"), background: MicronColor(micron: "999"))
        default: MicronStyle(foreground: MicronColor(micron: "000"), background: MicronColor(micron: "777"))
        }
    }
}

public enum MicronAlignment: String, Equatable, Sendable {
    case left, center, right
}

public struct MicronLink: Equatable, Hashable, Sendable {
    /// The raw target, resolved with `NomadURL.parse` against the current node.
    public var target: String
    /// Field names to submit (`*` = all) and `key=value` vars, from the link's third component.
    public var fields: [String]

    public init(target: String, fields: [String] = []) {
        self.target = target; self.fields = fields
    }
}

public struct MicronField: Equatable, Hashable, Sendable {
    public var name: String
    public var width: Int
    public var rows: Int
    public var masked: Bool
    public var initial: String
    public var style: MicronStyle
}

public struct MicronChoice: Equatable, Hashable, Sendable {
    public var name: String
    public var value: String
    public var label: String
    public var checked: Bool
    public var style: MicronStyle
}

public enum MicronElement: Equatable, Hashable, Sendable {
    case text(String, MicronStyle, link: MicronLink?)
    case field(MicronField)
    case checkbox(MicronChoice)
    case radio(MicronChoice)

    public var isText: Bool {
        if case .text = self { return true }
        return false
    }
}

public struct MicronLine: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text
        case heading(level: Int)
        case divider(Character)
    }

    public var id: Int
    public var kind: Kind
    public var alignment: MicronAlignment
    /// Leading indent in character cells (section depth).
    public var indent: Int
    public var elements: [MicronElement]
    /// Fills the whole row, as urwid's AttrMap does with the style in force at the end of the line.
    public var background: MicronColor?

    public var hasFormControls: Bool { elements.contains { !$0.isText } }
}

public struct MicronDocument: Equatable, Sendable {
    public var lines: [MicronLine]
    /// `#!bg=` / `#!fg=` page header colours.
    public var background: MicronColor?
    public var foreground: MicronColor?

    public init(lines: [MicronLine], background: MicronColor? = nil, foreground: MicronColor? = nil) {
        self.lines = lines; self.background = background; self.foreground = foreground
    }

    /// Every link in document order, for previews and tests.
    public var links: [MicronLink] {
        lines.flatMap { $0.elements }.compactMap {
            if case let .text(_, _, link?) = $0 { return link }
            return nil
        }
    }

    /// The page as plain text, one line per row, for selecting and copying. Indents become
    /// spaces, dividers a short rule, and checkboxes/radios their labels; fields are dropped.
    public var plainText: String {
        lines.map { line in
            let body: String
            switch line.kind {
            case let .divider(character):
                body = String(repeating: String(character), count: 32)
            case .text, .heading:
                body = line.elements.map { element in
                    switch element {
                    case let .text(string, _, _): string
                    case let .checkbox(choice), let .radio(choice): choice.label
                    case .field: ""
                    }
                }.joined()
            }
            return body.isEmpty ? "" : String(repeating: " ", count: line.indent) + body
        }.joined(separator: "\n")
    }
}

public enum MicronParser {
    static let sectionIndent = 2

    struct State {
        var literal = false
        var tableMode = false
        var depth = 0
        var style: MicronStyle
        var defaultStyle: MicronStyle
        var align: MicronAlignment = .left
    }

    public static func parse(_ markup: String) -> MicronDocument {
        let cleaned = String(markup.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.value >= 32 })
        let background = headerColor("#!bg=", in: cleaned)
        let foreground = headerColor("#!fg=", in: cleaned)
        let base = MicronStyle()
        var state = State(style: base, defaultStyle: base)
        var lines: [MicronLine] = []

        for raw in cleaned.split(separator: "\n", omittingEmptySubsequences: false) {
            if raw.isEmpty {
                lines.append(MicronLine(id: lines.count, kind: .text, alignment: state.align, indent: 0,
                                        elements: [], background: state.style.background))
            } else {
                parseLine(Array(raw), state: &state, into: &lines)
            }
        }
        return MicronDocument(lines: lines, background: background, foreground: foreground)
    }

    static func headerColor(_ key: String, in markup: String) -> MicronColor? {
        guard let start = markup.range(of: key) else { return nil }
        let rest = markup[start.upperBound...]
        let value = rest.prefix { $0 != "\n" }
        guard value.count == 3 || value.count == 6 else { return nil }
        return MicronColor(micron: String(value))
    }

    static func indent(_ depth: Int) -> Int { max(0, (depth - 1) * sectionIndent) }

    static func parseLine(_ input: [Character], state: inout State, into lines: inout [MicronLine]) {
        var line = input
        var preEscape = false
        guard !line.isEmpty else { return }

        if line == ["`", "="] {
            state.literal.toggle()
            return
        }

        if !state.literal {
            // Collapsible headings (`+> / `->) render as plain headings.
            if line.count >= 3, line[0] == "`", line[1] == "+" || line[1] == "-", line[2] == ">" {
                line.removeFirst(2)
            }
            // A heading containing a field loses its heading status.
            if line.first == ">", String(line).contains("`<") {
                line = Array(line.drop { $0 == ">" })
                guard !line.isEmpty else { return }
            }
            if line.first == "\\" {
                line.removeFirst()
                preEscape = true
            } else if line.first == "#" {
                return
            }

            if line.starts(with: ["`", "t"]) {
                state.tableMode.toggle()
                return
            }
            if !state.tableMode {
                if line.starts(with: ["`", "{"]) || line.starts(with: ["`", "("]) { return }
                if !preEscape, line.first == "<" {
                    state.depth = 0
                    parseLine(Array(line.dropFirst()), state: &state, into: &lines)
                    return
                }
                if !preEscape, line.first == ">" {
                    var level = 0
                    while level < line.count, line[level] == ">" { level += 1 }
                    state.depth = level
                    let text = Array(line.dropFirst(level))
                    guard !text.isEmpty else { return }
                    let latched = state.style
                    state.style = MicronStyle.heading(level)
                    let elements = makeOutput(text, state: &state, preEscape: false)
                    state.style = latched
                    guard !elements.isEmpty else { return }
                    var background: MicronColor?
                    if case let .text(_, style, _) = elements[0] { background = style.background }
                    lines.append(MicronLine(id: lines.count, kind: .heading(level: level), alignment: state.align,
                                            indent: indent(level), elements: elements, background: background))
                    return
                }
                if !preEscape, line.first == "-" {
                    var divider: Character = "\u{2500}"
                    if line.count == 2, let scalar = line[1].unicodeScalars.first, scalar.value >= 32 {
                        divider = line[1]
                    }
                    lines.append(MicronLine(id: lines.count, kind: .divider(divider), alignment: .left,
                                            indent: state.depth == 0 ? 0 : indent(state.depth),
                                            elements: [], background: state.style.background))
                    return
                }
            }
        }

        let elements = makeOutput(line, state: &state, preEscape: preEscape)
        guard !elements.isEmpty else { return }
        lines.append(MicronLine(id: lines.count, kind: .text, alignment: state.align,
                                indent: state.depth == 0 ? 0 : indent(state.depth),
                                elements: elements, background: state.style.background))
    }

    static func makeOutput(_ line: [Character], state: inout State, preEscape: Bool) -> [MicronElement] {
        if state.literal {
            let text = String(line) == "\\`=" ? "`=" : String(line)
            return [.text(text, state.style, link: nil)]
        }

        var output: [MicronElement] = []
        var part = ""
        var formatting = false
        var escape = preEscape
        var skip = 0

        func flush() {
            if !part.isEmpty {
                output.append(.text(part, state.style, link: nil))
                part = ""
            }
        }

        for i in line.indices {
            if skip > 0 { skip -= 1; continue }
            let c = line[i]

            if formatting {
                switch c {
                case "_": state.style.underline.toggle()
                case "!": state.style.bold.toggle()
                case "*": state.style.italic.toggle()
                case "F", "B":
                    if line.count >= i + 4 {
                        let spec: String
                        if line[i + 1] == "T", line.count >= i + 8 {
                            spec = String(line[(i + 2)..<(i + 8)]); skip = 7
                        } else {
                            spec = String(line[(i + 1)..<(i + 4)]); skip = 3
                        }
                        let color = MicronColor(micron: spec)
                        if c == "F" { state.style.foreground = color } else { state.style.background = color }
                    }
                case "f": state.style.foreground = state.defaultStyle.foreground
                case "b": state.style.background = state.defaultStyle.background
                case "`":
                    state.style = state.defaultStyle
                    state.align = .left
                case "c": state.align = .center
                case "l": state.align = .left
                case "r": state.align = .right
                case "a": state.align = .left
                case ":":
                    // Anchor declaration; anchors aren't supported yet, so just consume the name.
                    var end = i + 1
                    while end < line.count, line[end].isLetter || line[end].isNumber || line[end] == "_" || line[end] == "-" {
                        end += 1
                    }
                    skip = max(0, end - i - 1)
                case "<":
                    if let (element, consumed) = parseField(line, at: i, style: state.style) {
                        output.append(element)
                        skip = consumed
                    }
                case "[":
                    if let close = line[i...].firstIndex(of: "]") {
                        let data = String(line[(i + 1)..<close])
                        skip = close - i
                        let components = data.split(separator: "`", omittingEmptySubsequences: false).map(String.init)
                        var label = "", url = "", fields = ""
                        switch components.count {
                        case 1: url = data
                        case 2: label = components[0]; url = components[1]
                        case 3: label = components[0]; url = components[1]; fields = components[2]
                        default: break
                        }
                        if !url.isEmpty {
                            if label.isEmpty { label = url }
                            let fieldList = fields.isEmpty ? [] : fields.split(separator: "|").map(String.init)
                            output.append(.text(label, state.style, link: MicronLink(target: url, fields: fieldList)))
                        }
                    }
                default:
                    break
                }
                formatting = false
            } else {
                switch c {
                case "\\":
                    if escape { part.append(c); escape = false } else { escape = true }
                case "`":
                    if escape { part.append(c); escape = false } else { formatting = true; flush() }
                default:
                    part.append(c)
                    escape = false
                }
            }
        }
        flush()
        return output
    }

    /// `` `<name`initial> `` or `` `<flags|name|value|*`data> ``. Returns the element and how many
    /// characters after `<` it consumed (up to and including `>`).
    static func parseField(_ line: [Character], at i: Int, style: MicronStyle) -> (MicronElement, Int)? {
        let start = i + 1
        guard start <= line.count,
              let tick = line[start...].firstIndex(of: "`"),
              let close = line[tick...].firstIndex(of: ">") else { return nil }
        let content = String(line[start..<tick])
        let data = String(line[(tick + 1)..<close])

        var type = "field", name = content, value = "", masked = false, width = 24, rows = 1, prechecked = false
        if content.contains("|") {
            let comps = content.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            var flags = comps[0]
            name = comps[1]
            if flags.contains("^") { type = "radio"; flags = flags.replacingOccurrences(of: "^", with: "") }
            else if flags.contains("?") { type = "checkbox"; flags = flags.replacingOccurrences(of: "?", with: "") }
            else if flags.contains("!") { masked = true; flags = flags.replacingOccurrences(of: "!", with: "") }
            if !flags.isEmpty {
                let wr = flags.split(separator: "x", maxSplits: 1, omittingEmptySubsequences: false)
                if let w = Int(wr[0]) { width = min(w, 256) }
                if wr.count == 2, let r = Int(wr[1]) { rows = max(1, min(r, 256)) }
            }
            if comps.count > 2 { value = comps[2] }
            if comps.count > 3, comps[3] == "*" { prechecked = true }
        }

        let element: MicronElement
        switch type {
        case "checkbox", "radio":
            let choice = MicronChoice(name: name, value: value.isEmpty ? data : value, label: data,
                                      checked: prechecked, style: style)
            element = type == "radio" ? .radio(choice) : .checkbox(choice)
        default:
            element = .field(MicronField(name: name, width: width, rows: rows, masked: masked,
                                         initial: data, style: style))
        }
        return (element, close - i)
    }
}
