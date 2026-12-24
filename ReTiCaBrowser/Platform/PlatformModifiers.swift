import SwiftUI

/// Wrappers for iOS-only modifiers. Each is the original modifier on iOS and the closest Mac
/// behaviour (usually none) on macOS.
extension View {
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// For node addresses, hosts and form fields: no capitals, no corrections.
    func plainTextEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }

    func platformKeyboard(_ kind: PlatformKeyboard) -> some View {
        #if os(iOS)
        keyboardType({
            switch kind {
            case .url: .URL
            case .numberPad: .numberPad
            case .asciiCapable: .asciiCapable
            }
        }())
        #else
        self
        #endif
    }

    /// A right-click menu on the Mac only, for rows whose iPhone action is a swipe (`onDelete`):
    /// a mouse cannot swipe, so the action would be out of reach there. Nothing on iOS, where the
    /// swipe is already offered.
    func macContextMenu<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        #if os(macOS)
        contextMenu { items() }
        #else
        self
        #endif
    }

    /// A Mac sheet sizes to its content's ideal size, and a `List` or `Form` root has none, so the
    /// sheet collapses to a sliver. Nothing on iOS, where sheets take the screen's width.
    func macSheetFrame(minWidth: CGFloat = 420, minHeight: CGFloat = 360) -> some View {
        #if os(iOS)
        self
        #else
        frame(minWidth: minWidth, minHeight: minHeight)
        #endif
    }

    /// A Mac `Form` in its automatic (columns) style does not scroll. The grouped style scrolls,
    /// and matches what iOS draws already. Nothing on iOS.
    func scrollingFormStyle() -> some View {
        #if os(iOS)
        self
        #else
        formStyle(.grouped)
        #endif
    }
}

enum PlatformKeyboard {
    case url, numberPad, asciiCapable
}

extension ToolbarItemPlacement {
    static var barLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    static var barTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}

/// The words that differ between the iPhone and the Mac: where things are, and how a pointer
/// reaches them. The iPhone's text is the app's original wording, unchanged.
enum DeviceWording {
    #if os(macOS)
    static let emptyPage = "Enter a NomadNet node's address in the toolbar, or pick a node from Discover or Bookmarks in the sidebar."
    static let noBookmarks = "Choose Add Bookmark from the Bookmarks menu (⌘D) while viewing a page to save it here."
    static let emptyFolder = "Move bookmarks here from their right-click menu, or add them from a page."
    static let notConnected = "Not connected to any Reticulum node. Check the nodes in Settings (⌘,)."
    static let stopIdentifying = "Right-click a node to stop identifying to it. To add one, open the node and choose Identify to This Node from the page menu."
    /// Appended to the TCP nodes footer; the iPhone deletes by swiping, which needs no words.
    static let deleteNode = " Right-click a node to delete it."
    #else
    static let emptyPage = "Enter a NomadNet node's address above, or pick a node from Discover or Bookmarks."
    static let noBookmarks = "Choose Add Bookmark from the ⋯ menu while viewing a page to save it here."
    static let emptyFolder = "Move bookmarks here from their ⋯ menu, or add them from a page."
    static let notConnected = "Not connected to any Reticulum node. Check the Network tab."
    static let stopIdentifying = "Swipe a node to stop identifying to it. To add one, open the node and choose Identify to This Node from the page menu."
    static let deleteNode = ""
    #endif
}
