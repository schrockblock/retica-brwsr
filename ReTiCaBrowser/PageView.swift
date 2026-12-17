import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// Renders a Micron document the way NomadNet's terminal UI does: monospaced, dark by default,
/// one row per line. Links ride on AttributedString `.link`s with a private scheme that encodes
/// the line and element, resolved back to the `MicronLink` in `openURL`.
struct PageView: View {
    let store: StoreOf<BrowserFeature>
    let document: MicronDocument

    static let fontSize: CGFloat = 13
    static var charWidth: CGFloat { fontSize * 0.6 }
    static var lineHeight: CGFloat { UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular).lineHeight }
    /// The space a text view keeps above and below its text.
    static let editorInsets: CGFloat = 16
    static let linkScheme = "micron-link"

    private var foreground: Color { document.foreground.map(Color.init) ?? Color(white: 0.87) }
    private var background: Color { document.background.map(Color.init) ?? Color(white: 0.07) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(store.wrapLines ? [.vertical] : [.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(document.lines) { line in
                        MicronLineView(store: store, line: line, foreground: foreground,
                                       wrap: store.wrapLines, viewportWidth: geometry.size.width - 16)
                    }
                }
                .padding(8)
            }
            // Return adds a line in a multi-line field, so dragging the page puts the keyboard away.
            .scrollDismissesKeyboard(.interactively)
        }
        .font(.system(size: Self.fontSize, design: .monospaced))
        .foregroundStyle(foreground)
        .background(background)
        .tint(Color(red: 0.45, green: 0.75, blue: 1))
        .environment(\.colorScheme, .dark)
        .environment(\.openURL, OpenURLAction { url in
            guard let link = link(for: url) else { return .systemAction }
            store.send(.linkTapped(link))
            return .handled
        })
    }

    private func link(for url: URL) -> MicronLink? {
        guard url.scheme == Self.linkScheme,
              let lineID = url.host().flatMap(Int.init),
              let index = Int(url.lastPathComponent),
              document.lines.indices.contains(lineID),
              document.lines[lineID].elements.indices.contains(index),
              case let .text(_, _, link?) = document.lines[lineID].elements[index]
        else { return nil }
        return link
    }
}

private struct MicronLineView: View {
    let store: StoreOf<BrowserFeature>
    let line: MicronLine
    let foreground: Color
    let wrap: Bool
    let viewportWidth: CGFloat

    var body: some View {
        content
            .padding(.leading, CGFloat(line.indent) * PageView.charWidth)
            .frame(minWidth: wrap ? nil : viewportWidth, maxWidth: wrap ? .infinity : nil,
                   alignment: frameAlignment)
            .background(line.background.map(Color.init) ?? .clear)
    }

    @ViewBuilder
    private var content: some View {
        switch line.kind {
        case let .divider(character):
            Text(String(repeating: String(character), count: 300))
                .lineLimit(1)
                .fixedSize()
                .frame(width: max(0, viewportWidth - CGFloat(line.indent) * PageView.charWidth * 2),
                       alignment: .leading)
                .clipped()
                .opacity(0.7)
        case .text, .heading:
            if line.elements.isEmpty {
                Text(" ")
            } else if line.hasFormControls {
                FlowLayout {
                    ForEach(Array(line.elements.enumerated()), id: \.offset) { index, element in
                        FormElementView(store: store, element: element,
                                        text: attributed([(index, element)]))
                    }
                }
            } else {
                // Long-press a line to copy it; "Select Text" in the menu allows finer selection.
                // Not `.textSelection`: a selectable line also takes taps just outside itself, so
                // with rows this close it swallowed every tap on a link in the line above it.
                Text(attributed(Array(line.elements.enumerated())))
                    .multilineTextAlignment(textAlignment)
                    .fixedSize(horizontal: !wrap, vertical: false)
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = plainText
                        }
                    }
            }
        }
    }

    private var plainText: String {
        line.elements.map { element in
            if case let .text(string, _, _) = element { string } else { "" }
        }.joined()
    }

    private func attributed(_ elements: [(Int, MicronElement)]) -> AttributedString {
        var result = AttributedString()
        for (index, element) in elements {
            guard case let .text(string, style, link) = element else { continue }
            var part = AttributedString(string)
            part.foregroundColor = style.foreground.map(Color.init) ?? foreground
            if let background = style.background { part.backgroundColor = Color(background) }
            var intent: InlinePresentationIntent = []
            if style.bold { intent.insert(.stronglyEmphasized) }
            if style.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if style.underline { part.underlineStyle = .single }
            if link != nil {
                part.link = URL(string: "\(PageView.linkScheme)://\(line.id)/\(index)")
                part.underlineStyle = .single
            }
            result += part
        }
        return result
    }

    private var frameAlignment: Alignment {
        switch line.alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }

    private var textAlignment: TextAlignment {
        switch line.alignment {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }
}

private struct FormElementView: View {
    let store: StoreOf<BrowserFeature>
    let element: MicronElement
    let text: AttributedString

    var body: some View {
        switch element {
        case .text:
            Text(text)
        case let .field(field):
            let binding = Binding<String>(
                get: { store.current.form.text[field.name] ?? "" },
                set: { store.send(.fieldChanged(name: field.name, text: $0)) })
            Group {
                if field.masked {
                    SecureField("", text: binding)
                } else if field.rows > 1 {
                    MultiLineField(text: binding, rows: field.rows, name: field.name)
                } else {
                    TextField("", text: binding)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(width: min(CGFloat(field.width) * PageView.charWidth, 320))
            .background(field.style.background.map(Color.init) ?? Color(white: 0.2))
        case let .checkbox(choice):
            let checked = store.current.form.checked.contains(.init(name: choice.name, value: choice.value))
            Button {
                store.send(.checkboxToggled(name: choice.name, value: choice.value))
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                    Text(choice.label)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case let .radio(choice):
            let selected = store.current.form.radio[choice.name] == choice.value
            Button {
                store.send(.radioSelected(name: choice.name, value: choice.value))
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    Text(choice.label)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// A form field with more than one row. A text view, not a vertical `TextField`: Return always
/// adds a line break, and text longer than the field's rows scrolls inside it instead of being
/// cut. The value goes out whole, line breaks included. Since Return no longer puts the keyboard
/// away, a Done button above the keyboard does.
private struct MultiLineField: View {
    @Binding var text: String
    let rows: Int
    let name: String
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .focused($focused)
            .scrollContentBackground(.hidden)
            .frame(height: CGFloat(rows) * PageView.lineHeight + PageView.editorInsets)
            .accessibilityIdentifier("field-\(name)")
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if focused {
                        Spacer()
                        Button("Done") { focused = false }
                    }
                }
            }
    }
}

/// Lays children out left to right, wrapping to a new row when one doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + size.width > width {
                rows.append(Row())
            }
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

extension Color {
    init(_ micron: MicronColor) {
        self.init(red: micron.red, green: micron.green, blue: micron.blue)
    }
}
