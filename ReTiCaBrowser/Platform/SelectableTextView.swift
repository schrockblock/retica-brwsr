import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The monospaced font pages are drawn in, as the platform's font type.
enum PageFont {
    static func lineHeight(ofSize size: CGFloat) -> CGFloat {
        #if os(iOS)
        UIFont.monospacedSystemFont(ofSize: size, weight: .regular).lineHeight
        #else
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        return ceil(font.ascender - font.descender + font.leading)
        #endif
    }
}

/// Read-only text in a native text view, so any range can be selected and copied — SwiftUI's
/// `.textSelection` on iOS only copies a whole `Text` at a time.
struct SelectableTextView {
    let text: String
}

#if os(iOS)
extension SelectableTextView: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .monospacedSystemFont(ofSize: PageView.fontSize, weight: .regular)
        view.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        view.alwaysBounceVertical = true
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
#elseif os(macOS)
extension SelectableTextView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.font = .monospacedSystemFont(ofSize: PageView.fontSize, weight: .regular)
        view.textContainerInset = NSSize(width: 8, height: 12)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
    }
}
#endif
