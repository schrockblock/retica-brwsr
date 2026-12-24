import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct BrowserView: View {
    @Bindable var store: StoreOf<BrowserFeature>
    @FocusState private var addressFocused: Bool
    @State private var isAddingBookmark = false
    @State private var isSelectingText = false
    /// The node the user asked to identify to while the device has no identity yet.
    @State private var nodeAwaitingIdentity: Data?
    #if os(macOS)
    @Environment(BrowserRequests.self) private var requests
    #endif

    var body: some View {
        #if os(iOS)
        NavigationStack {
            page
                .navigationTitle(store.pageTitle ?? "New Tab")
                .inlineNavigationTitle()
                .toolbar { phoneToolbar }
                .sheet(isPresented: $store.isShowingTabs) {
                    TabSwitcherView(store: store)
                }
                .modifier(sheets)
        }
        #else
        page
            // The title names the window in the Window menu and Mission Control; the toolbar
            // leaves it out, as Safari does, so the address field and buttons have the room.
            .navigationTitle(store.pageTitle ?? "New Tab")
            .modifier(HiddenToolbarTitle())
            .toolbar { macToolbar }
            .modifier(sheets)
            .onChange(of: requests.focusAddress) { _, _ in addressFocused = true }
            .onChange(of: requests.toggleBookmark) { _, _ in toggleBookmark() }
            .onChange(of: requests.selectText) { _, _ in
                if store.current.page != nil { isSelectingText = true }
            }
            // A new tab starts empty: put the cursor where its address goes, as Safari does.
            .onChange(of: store.selectedTabID) { _, _ in
                if store.current.page == nil, store.current.load == nil { addressFocused = true }
            }
        #endif
    }

    private var page: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            addressBar
            #else
            TabStrip(store: store)
            Divider()
            #endif
            if let load = store.current.load { LoadingBar(load: load) }
            if let error = store.current.error { errorBanner(error) }
            content
        }
        // Without a page the content has no height of its own, and the stack would sit in the
        // middle of the window, tab strip and all.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var sheets: BrowserSheets {
        BrowserSheets(store: store, isAddingBookmark: $isAddingBookmark,
                      isSelectingText: $isSelectingText, nodeAwaitingIdentity: $nodeAwaitingIdentity)
    }

    /// Removing is immediate; adding asks for a title and folder.
    private func toggleBookmark() {
        guard store.current.page != nil else { return }
        if store.isBookmarked { store.send(.bookmarkTapped) } else { isAddingBookmark = true }
    }

    /// The menu's "Identify to This Node" switch. Turning it on for the first time on a device
    /// with no identity asks first, because that creates one.
    private func identifyBinding(for node: Data) -> Binding<Bool> {
        Binding(
            get: { store.identifiesToCurrentNode },
            set: { on in
                if on, store.identity == .absent {
                    nodeAwaitingIdentity = node
                } else {
                    store.send(.setIdentify(node: node, on: on))
                }
            })
    }

    @ViewBuilder
    private var identifyIcon: some View {
        if store.identifiesToCurrentNode {
            Image(systemName: "person.badge.key.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Identifying to this node")
        } else {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(.secondary)
        }
    }

    private var addressField: some View {
        TextField("Node address (hash or hash:/page/…)", text: $store.current.addressText)
            .font(.system(.footnote, design: .monospaced))
            .plainTextEntry()
            .platformKeyboard(.asciiCapable)
            .submitLabel(.go)
            .focused($addressFocused)
            .onSubmit {
                store.send(.addressSubmitted)
                #if os(macOS)
                addressFocused = false
                #endif
            }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            identifyIcon
            addressField
            if addressFocused, !store.current.addressText.isEmpty {
                Button { $store.current.addressText.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.footnote)
            Spacer(minLength: 0)
            Button { store.send(.dismissError) } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
    }

    @ViewBuilder
    private var content: some View {
        if let page = store.current.page {
            PageView(store: store, document: page.document)
                .id("\(store.current.id)\(page.url.string)")
        } else if store.current.load == nil {
            ContentUnavailableView {
                Label("No page loaded", systemImage: "globe")
            } description: {
                Text(DeviceWording.emptyPage)
            }
            .frame(maxHeight: .infinity)
        } else {
            Spacer()
        }
    }

    @ViewBuilder
    private var reloadOrStop: some View {
        if store.current.load != nil {
            Button { store.send(.stopTapped) } label: { Label("Stop", systemImage: "xmark") }
                .help("Stop loading this page")
        } else {
            Button { store.send(.reloadTapped) } label: { Label("Reload", systemImage: "arrow.clockwise") }
                .disabled(store.current.page == nil)
                .help("Reload this page")
        }
    }

    @ViewBuilder
    private var backForward: some View {
        Button { store.send(.backTapped) } label: { Label("Back", systemImage: "chevron.backward") }
            .disabled(store.current.back.isEmpty)
            .help("Go back")
        Button { store.send(.forwardTapped) } label: { Label("Forward", systemImage: "chevron.forward") }
            .disabled(store.current.forward.isEmpty)
            .help("Go forward")
    }

    /// The page's own actions: the ⋯ menu on iPhone, the toolbar's page menu on the Mac.
    @ViewBuilder
    private var pageMenuItems: some View {
        Button { store.send(.newTabTapped) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
        Button { toggleBookmark() } label: {
            Label(store.isBookmarked ? "Remove Bookmark" : "Add Bookmark",
                  systemImage: store.isBookmarked ? "bookmark.slash" : "bookmark")
        }
        .disabled(store.current.page == nil)
        if let node = store.currentNode {
            // Off by default for every node. Changing it reconnects and reloads the page.
            Toggle(isOn: identifyBinding(for: node)) {
                Label("Identify to This Node", systemImage: "person.badge.key")
            }
        }
        Button {
            store.send(.wrapLinesToggled)
        } label: {
            Label(store.wrapLines ? "Don't Wrap Lines" : "Wrap Lines",
                  systemImage: store.wrapLines ? "arrow.left.and.right.text.vertical" : "text.alignleft")
        }
        if let page = store.current.page {
            Button {
                isSelectingText = true
            } label: {
                Label("Select Text", systemImage: "text.cursor")
            }
            Button {
                Pasteboard.copy(page.document.plainText)
            } label: {
                Label("Copy Page Text", systemImage: "doc.plaintext")
            }
            Button {
                Pasteboard.copy(page.url.string)
            } label: {
                Label("Copy Address", systemImage: "doc.on.doc")
            }
            ShareLink(item: page.markup, preview: SharePreview(page.url.string)) {
                Label("Share Page Source", systemImage: "square.and.arrow.up")
            }
        }
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private var phoneToolbar: some ToolbarContent {
        // Top bar, not .bottomBar: on iOS 26 the floating tab bar covers a bottom toolbar.
        ToolbarItemGroup(placement: .barLeading) {
            backForward.labelStyle(.iconOnly)
        }
        ToolbarItemGroup(placement: .barTrailing) {
            reloadOrStop.labelStyle(.iconOnly)
            // Tap: show tabs. Long press: new tab.
            Menu {
                Button { store.send(.newTabTapped) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            } label: {
                TabCountBadge(count: store.tabs.count)
            } primaryAction: {
                $store.isShowingTabs.wrappedValue = true
            }
            .accessibilityLabel("Tabs")
            Menu {
                pageMenuItems
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }
    #endif

    #if os(macOS)
    @ToolbarContentBuilder
    private var macToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            backForward
        }
        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                identifyIcon
                addressField
                    .textFieldStyle(.roundedBorder)
            }
            .frame(minWidth: 200, idealWidth: 420, maxWidth: 600)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            reloadOrStop
            Button {
                $store.isShowingTabs.wrappedValue.toggle()
            } label: {
                Label("Show All Tabs", systemImage: "square.on.square")
            }
            .help("Show all tabs")
            .popover(isPresented: $store.isShowingTabs, arrowEdge: .bottom) {
                TabSwitcherView(store: store)
            }
            Menu {
                pageMenuItems
            } label: {
                Label("Page", systemImage: "ellipsis.circle")
            }
            .help("Bookmark, identify, copy or share this page")
        }
    }
    #endif
}

#if os(macOS)
/// Leaves the window title out of the toolbar (macOS 15 and later; macOS 14 has no way to).
private struct HiddenToolbarTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}
#endif

/// The sheets and the identity question both layouts present from the browser.
private struct BrowserSheets: ViewModifier {
    let store: StoreOf<BrowserFeature>
    @Binding var isAddingBookmark: Bool
    @Binding var isSelectingText: Bool
    @Binding var nodeAwaitingIdentity: Data?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isAddingBookmark) {
                if let page = store.current.page {
                    AddBookmarkSheet(store: store, url: page.url, title: store.pageTitle ?? page.url.string)
                }
            }
            .sheet(isPresented: $isSelectingText) {
                if let page = store.current.page {
                    SelectTextSheet(title: store.pageTitle ?? page.url.string, text: page.document.plainText)
                }
            }
            .confirmationDialog("Create an identity?", isPresented: Binding(
                get: { nodeAwaitingIdentity != nil },
                set: { if !$0 { nodeAwaitingIdentity = nil } }), titleVisibility: .visible) {
                Button("Create Identity and Identify") {
                    if let node = nodeAwaitingIdentity { store.send(.setIdentify(node: node, on: true)) }
                    nodeAwaitingIdentity = nil
                }
                Button("Cancel", role: .cancel) { nodeAwaitingIdentity = nil }
            } message: {
                Text(IdentityCopy.creating)
            }
    }
}

/// The tab count in a rounded square, like Safari's tabs button.
struct TabCountBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "∞" : "\(count)")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .frame(minWidth: 20, minHeight: 20)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(lineWidth: 1.5))
            .padding(2)
    }
}

/// The page as plain text in a read-only native text view, so any range can be selected and
/// copied — SwiftUI's `.textSelection` on iOS only copies a whole `Text` at a time.
struct SelectTextSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .navigationTitle(title)
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Copy All") {
                            Pasteboard.copy(text)
                            dismiss()
                        }
                    }
                }
        }
        .macSheetFrame(minWidth: 600, minHeight: 480)
    }
}

struct LoadingBar: View {
    let load: BrowserFeature.Load

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if case let .receiving(fraction) = load.phase {
                ProgressView(value: fraction)
            }
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        #if os(macOS)
        .padding(.top, 6)
        #endif
        .padding(.bottom, 6)
    }

    var status: String {
        switch load.phase {
        case .findingPath: "Looking for a path to the node…"
        case .connecting: "Establishing a link…"
        case .queued: "Waiting for another tab's request to this node…"
        case .requesting: "Requesting \(load.url.path)…"
        case let .receiving(fraction): "Receiving… \(Int(fraction * 100))%"
        }
    }
}
