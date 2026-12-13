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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                addressBar
                if let load = store.current.load { LoadingBar(load: load) }
                if let error = store.current.error { errorBanner(error) }
                content
            }
            .navigationTitle(store.pageTitle ?? "New Tab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(isPresented: $store.isShowingTabs) {
                TabSwitcherView(store: store)
            }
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

    private var addressBar: some View {
        HStack(spacing: 8) {
            if store.identifiesToCurrentNode {
                Image(systemName: "person.badge.key.fill")
                    .foregroundStyle(.tint)
                    .accessibilityLabel("Identifying to this node")
            } else {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(.secondary)
            }
            TextField("Node address (hash or hash:/page/…)", text: $store.current.addressText)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { store.send(.addressSubmitted) }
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
                Text("Enter a NomadNet node's address above, or pick a node from Discover or Bookmarks.")
            }
        } else {
            Spacer()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // Top bar, not .bottomBar: on iOS 26 the floating tab bar covers a bottom toolbar.
        ToolbarItemGroup(placement: .topBarLeading) {
            Button { store.send(.backTapped) } label: { Image(systemName: "chevron.backward") }
                .disabled(store.current.back.isEmpty)
            Button { store.send(.forwardTapped) } label: { Image(systemName: "chevron.forward") }
                .disabled(store.current.forward.isEmpty)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if store.current.load != nil {
                Button { store.send(.stopTapped) } label: { Image(systemName: "xmark") }
            } else {
                Button { store.send(.reloadTapped) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(store.current.page == nil)
            }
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
                Button { store.send(.newTabTapped) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
                Button {
                    // Removing is immediate; adding asks for a title and folder.
                    if store.isBookmarked { store.send(.bookmarkTapped) } else { isAddingBookmark = true }
                } label: {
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
                        UIPasteboard.general.string = page.document.plainText
                    } label: {
                        Label("Copy Page Text", systemImage: "doc.plaintext")
                    }
                    Button {
                        UIPasteboard.general.string = page.url.string
                    } label: {
                        Label("Copy Address", systemImage: "doc.on.doc")
                    }
                    ShareLink(item: page.markup, preview: SharePreview(page.url.string)) {
                        Label("Share Page Source", systemImage: "square.and.arrow.up")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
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

/// The page as plain text in a read-only UITextView, so any range can be selected and copied —
/// SwiftUI's `.textSelection` on iOS only copies a whole `Text` at a time.
struct SelectTextSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: text)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Copy All") {
                            UIPasteboard.general.string = text
                            dismiss()
                        }
                    }
                }
        }
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: String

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
