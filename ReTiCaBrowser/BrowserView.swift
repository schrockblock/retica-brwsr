import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct BrowserView: View {
    @Bindable var store: StoreOf<BrowserFeature>
    @FocusState private var addressFocused: Bool
    @State private var isAddingBookmark = false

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
        }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(.secondary)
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
                Button {
                    store.send(.wrapLinesToggled)
                } label: {
                    Label(store.wrapLines ? "Don't Wrap Lines" : "Wrap Lines",
                          systemImage: store.wrapLines ? "arrow.left.and.right.text.vertical" : "text.alignleft")
                }
                if let page = store.current.page {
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
