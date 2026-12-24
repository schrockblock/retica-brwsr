#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The system pasteboard, for plain text.
enum Pasteboard {
    static func copy(_ string: String) {
        #if os(iOS)
        UIPasteboard.general.string = string
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #endif
    }
}
