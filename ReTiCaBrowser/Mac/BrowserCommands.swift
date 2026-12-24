#if os(macOS)
import AppKit
import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// What the menu bar has asked of the window, for things only a view can do (move focus, present
/// a sheet). Counters, not flags, so asking twice is two requests; the browser acts on each change.
/// One instance shared by the menu bar and the window, not a focused value: a focused value is nil
/// unless the window is key, which leaves the menu items greyed out.
@MainActor @Observable
final class BrowserRequests {
    private(set) var focusAddress = 0
    private(set) var toggleBookmark = 0
    private(set) var selectText = 0
    /// The sidebar section the menu bar last asked for; the window opens its sidebar to it on
    /// each change of `showSidebar`.
    private(set) var sidebarSection: SidebarSection = .bookmarks
    private(set) var showSidebar = 0

    func requestFocusAddress() { focusAddress += 1 }
    func requestToggleBookmark() { toggleBookmark += 1 }
    func requestSelectText() { selectText += 1 }
    func requestSidebar(_ section: SidebarSection) {
        sidebarSection = section
        showSidebar += 1
    }
}

/// The browser's menu bar, laid out as Safari's: File has New Tab and Close Tab, View has Reload
/// and Stop, History goes Back and Forward, Bookmarks adds them, Window moves between tabs.
///
/// Each group's items are a view of their own, not inline in `body`: a view's body tracks the
/// store's state, so the items enable and disable themselves as pages load.
struct BrowserCommands: Commands {
    let store: StoreOf<BrowserFeature>
    let requests: BrowserRequests

    static let nomadNetURL = URL(string: "https://github.com/markqvist/NomadNet")!
    static let manualURL = URL(string: "https://reticulum.network/manual/")!

    var body: some Commands {
        // One window, so no New Window: ⌘N and ⌘T both open a tab.
        CommandGroup(replacing: .newItem) {
            FileItems(store: store, requests: requests)
        }
        // Replaces Close (⌘W): in a browser ⌘W closes the tab, ⇧⌘W the window.
        CommandGroup(replacing: .saveItem) {
            CloseItems(store: store)
        }
        CommandGroup(before: .toolbar) {
            ViewItems(store: store, requests: requests)
        }
        CommandMenu("History") {
            HistoryItems(store: store)
        }
        CommandMenu("Bookmarks") {
            BookmarkItems(store: store, requests: requests)
        }
        CommandGroup(before: .windowList) {
            TabItems(store: store)
        }
        CommandGroup(replacing: .help) {
            Link("NomadNet", destination: Self.nomadNetURL)
            Link("Reticulum Manual", destination: Self.manualURL)
        }
    }
}

private struct FileItems: View {
    let store: StoreOf<BrowserFeature>
    let requests: BrowserRequests
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Tab") {
            // The window may be closed or minimized: what was asked for must be seen.
            openWindow(id: mainWindowID)
            store.send(.newTabTapped)
            requests.requestFocusAddress()
        }
        .keyboardShortcut("t")
        Button("Open Location…") {
            openWindow(id: mainWindowID)
            requests.requestFocusAddress()
        }
        .keyboardShortcut("l")
    }
}

private struct CloseItems: View {
    let store: StoreOf<BrowserFeature>

    var body: some View {
        Button("Close Tab") { store.send(.closeTab(store.selectedTabID)) }
            .keyboardShortcut("w")
        Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
            .keyboardShortcut("w", modifiers: [.command, .shift])
    }
}

private struct ViewItems: View {
    let store: StoreOf<BrowserFeature>
    let requests: BrowserRequests

    var body: some View {
        if store.current.load != nil {
            Button("Stop") { store.send(.stopTapped) }
                .keyboardShortcut(".")
        } else {
            Button("Reload Page") { store.send(.reloadTapped) }
                .keyboardShortcut("r")
                .disabled(store.current.page == nil)
        }
        Button(store.wrapLines ? "Don't Wrap Lines" : "Wrap Lines") { store.send(.wrapLinesToggled) }
        Button("Select Text…") { requests.requestSelectText() }
            .disabled(store.current.page == nil)
        Button("Show All Tabs") { store.send(.binding(.set(\.isShowingTabs, true))) }
            .keyboardShortcut("\\", modifiers: [.command, .shift])
        Divider()
    }
}

private struct HistoryItems: View {
    let store: StoreOf<BrowserFeature>

    var body: some View {
        Button("Back") { store.send(.backTapped) }
            .keyboardShortcut("[")
            .disabled(store.current.back.isEmpty)
        Button("Forward") { store.send(.forwardTapped) }
            .keyboardShortcut("]")
            .disabled(store.current.forward.isEmpty)
    }
}

private struct BookmarkItems: View {
    let store: StoreOf<BrowserFeature>
    let requests: BrowserRequests
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(store.isBookmarked ? "Remove Bookmark" : "Add Bookmark…") {
            openWindow(id: mainWindowID)
            requests.requestToggleBookmark()
        }
        .keyboardShortcut("d")
        .disabled(store.current.page == nil)
        Divider()
        Button("Show Bookmarks") {
            openWindow(id: mainWindowID)
            requests.requestSidebar(.bookmarks)
        }
        .keyboardShortcut("b", modifiers: [.command, .option])
        Button("Show Discover") {
            openWindow(id: mainWindowID)
            requests.requestSidebar(.discover)
        }
        .keyboardShortcut("d", modifiers: [.command, .option])
    }
}

/// Next and previous tab, and ⌘1–⌘9 (⌘9 is the last tab, as in Safari).
private struct TabItems: View {
    let store: StoreOf<BrowserFeature>

    private var index: Int { store.tabs.index(id: store.selectedTabID) ?? 0 }

    var body: some View {
        Button("Show Previous Tab") { select(index - 1) }
            .keyboardShortcut("[", modifiers: [.command, .shift])
            .disabled(store.tabs.count < 2)
        Button("Show Next Tab") { select(index + 1) }
            .keyboardShortcut("]", modifiers: [.command, .shift])
            .disabled(store.tabs.count < 2)
        ForEach(1...9, id: \.self) { number in
            Button(number == 9 ? "Last Tab" : "Tab \(number)") {
                select(number == 9 ? store.tabs.count - 1 : number - 1, wrapping: false)
            }
            .keyboardShortcut(KeyEquivalent(Character("\(number)")))
            .disabled(number != 9 && number > store.tabs.count)
        }
        Divider()
    }

    private func select(_ target: Int, wrapping: Bool = true) {
        let count = store.tabs.count
        guard count > 0 else { return }
        let resolved = wrapping ? (target % count + count) % count : target
        guard store.tabs.indices.contains(resolved) else { return }
        store.send(.selectTab(store.tabs[resolved].id))
    }
}
#endif
