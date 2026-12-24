#if os(macOS)
import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// The one window's id, for `openWindow` from the menu bar.
let mainWindowID = "main"

/// The window's size. Left to itself a split view opens small and can be dragged down until the
/// toolbar's address field and the tab strip have no room.
enum MainWindowSize {
    /// Where the window opens the first time; macOS remembers the user's own size after that.
    static let initial = CGSize(width: 1100, height: 760)
    static let minimum = CGSize(width: 640, height: 420)
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case bookmarks, discover
    var id: Self { self }

    var title: String {
        switch self {
        case .bookmarks: "Bookmarks"
        case .discover: "Discover"
        }
    }

    var systemImage: String {
        switch self {
        case .bookmarks: "bookmark"
        case .discover: "dot.radiowaves.left.and.right"
        }
    }
}

/// The Mac layout. Where the iPhone has four tabs, the Mac has a browser window as Safari's:
/// Bookmarks and Discover in the sidebar (⌥⌘B, ⌥⌘D), the page with its tab strip beside them,
/// and the Network tab in Settings (⌘,).
struct MacRootView: View {
    let store: StoreOf<BrowserFeature>
    @Environment(BrowserRequests.self) private var requests
    @State private var columns: NavigationSplitViewVisibility = .all
    @AppStorage("sidebarSection") private var section: SidebarSection = .bookmarks

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            MacSidebar(store: store, section: $section)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 400)
        } detail: {
            BrowserView(store: store)
        }
        .onChange(of: requests.showSidebar) { _, _ in
            section = requests.sidebarSection
            withAnimation { columns = .all }
        }
        .frame(minWidth: MainWindowSize.minimum.width, minHeight: MainWindowSize.minimum.height)
    }
}

private struct MacSidebar: View {
    let store: StoreOf<BrowserFeature>
    @Binding var section: SidebarSection

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $section) {
                ForEach(SidebarSection.allCases) { section in
                    Label(section.title, systemImage: section.systemImage).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            switch section {
            case .bookmarks:
                BookmarkSidebarList(store: store)
            case .discover:
                DiscoverList(store: store)
                    .listStyle(.sidebar)
                    .safeAreaInset(edge: .bottom) {
                        if !store.discoveredNodes.isEmpty {
                            HStack {
                                Text(store.discoveredNodes.count == 1 ? "1 node" : "\(store.discoveredNodes.count) nodes")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Clear") { store.send(.clearDiscoveredNodes) }
                                    .buttonStyle(.borderless)
                            }
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.bar)
                        }
                    }
            }
        }
    }
}

/// Bookmarks as a folder tree, as Safari's sidebar shows them: each folder a disclosure row with
/// its subfolders and bookmarks inside. Right-click for each row's actions.
private struct BookmarkSidebarList: View {
    let store: StoreOf<BrowserFeature>
    @State private var editing: BookmarkEdit?

    var body: some View {
        Group {
            if store.bookmarks.isEmpty, store.bookmarkFolders.isEmpty {
                ContentUnavailableView {
                    Label("No bookmarks", systemImage: "bookmark")
                } description: {
                    Text(DeviceWording.noBookmarks)
                }
            } else {
                List {
                    BookmarkTreeRows(store: store, folderID: nil, editing: $editing)
                }
                .listStyle(.sidebar)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    editing = .newFolder(parentID: nil)
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("New folder. Deleting a folder keeps what's in it, moved up a level.")
                Spacer()
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .modifier(BookmarkEditor(store: store, editing: $editing))
    }
}

/// One folder's rows (nil = the top level): its subfolders as disclosure groups, then its bookmarks,
/// which can be dragged to reorder.
private struct BookmarkTreeRows: View {
    let store: StoreOf<BrowserFeature>
    let folderID: UUID?
    @Binding var editing: BookmarkEdit?

    var body: some View {
        let folders = store.state.folders(in: folderID)
        let bookmarks = store.state.bookmarks(in: folderID)
        ForEach(folders) { folder in
            DisclosureGroup {
                BookmarkTreeRows(store: store, folderID: folder.id, editing: $editing)
            } label: {
                Label(folder.name, systemImage: "folder")
                    .contextMenu { BookmarkFolderMenu(store: store, folder: folder, editing: $editing) }
            }
        }
        ForEach(bookmarks) { bookmark in
            BookmarkRow(store: store, bookmark: bookmark, editing: $editing)
        }
        .onMove { store.send(.moveBookmarks(folderID: folderID, $0, $1)) }
        if folderID != nil, folders.isEmpty, bookmarks.isEmpty {
            Text("Empty")
                .foregroundStyle(.tertiary)
                .help(DeviceWording.emptyFolder)
        }
    }
}
#endif
