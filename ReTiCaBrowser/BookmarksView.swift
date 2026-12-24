import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// The Bookmarks tab on iPhone: folders open as their own screens. The Mac shows the same
/// bookmarks as a folder tree in the window's sidebar (`BookmarkSidebarList`).
struct BookmarksView: View {
    let store: StoreOf<BrowserFeature>

    var body: some View {
        NavigationStack {
            BookmarkFolderList(store: store, folderID: nil)
                .navigationDestination(for: UUID.self) { id in
                    BookmarkFolderList(store: store, folderID: id)
                }
        }
    }
}

/// One folder's contents (nil = the top level): subfolders first, then bookmarks.
private struct BookmarkFolderList: View {
    let store: StoreOf<BrowserFeature>
    let folderID: UUID?

    @State private var editing: BookmarkEdit?

    private var title: String {
        folderID.flatMap { id in store.bookmarkFolders.first { $0.id == id }?.name } ?? "Bookmarks"
    }

    var body: some View {
        let folders = store.state.folders(in: folderID)
        let bookmarks = store.state.bookmarks(in: folderID)
        Group {
            if folders.isEmpty, bookmarks.isEmpty {
                ContentUnavailableView {
                    Label(folderID == nil ? "No bookmarks" : "Empty folder", systemImage: "bookmark")
                } description: {
                    Text(folderID == nil ? DeviceWording.noBookmarks : DeviceWording.emptyFolder)
                }
            } else {
                List {
                    if !folders.isEmpty {
                        Section {
                            ForEach(folders) { folder in
                                NavigationLink(value: folder.id) {
                                    Label(folder.name, systemImage: "folder")
                                }
                                .contextMenu { BookmarkFolderMenu(store: store, folder: folder, editing: $editing) }
                                .swipeActions {
                                    Button(role: .destructive) { store.send(.deleteFolder(id: folder.id)) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        } footer: {
                            Text("Deleting a folder keeps what's in it, moved up a level.")
                        }
                    }
                    Section {
                        ForEach(bookmarks) { bookmark in
                            BookmarkRow(store: store, bookmark: bookmark, editing: $editing)
                        }
                        .onDelete { store.send(.deleteBookmarks(folderID: folderID, $0)) }
                        .onMove { store.send(.moveBookmarks(folderID: folderID, $0, $1)) }
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .barTrailing) {
                Button {
                    editing = .newFolder(parentID: folderID)
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("New Folder")
            }
            #if os(iOS)
            if !bookmarks.isEmpty {
                ToolbarItem(placement: .barTrailing) { EditButton() }
            }
            #endif
        }
        .modifier(BookmarkEditor(store: store, editing: $editing))
    }
}

/// A bookmark: click to open it here; its menu opens it in a new tab, renames, moves or deletes it.
struct BookmarkRow: View {
    let store: StoreOf<BrowserFeature>
    let bookmark: Bookmark
    @Binding var editing: BookmarkEdit?

    var body: some View {
        Button {
            store.send(.open(bookmark.url))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(bookmark.url.string)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(bookmark.url.string)
        .contextMenu {
            Button { store.send(.openInNewTab(bookmark.url)) } label: {
                Label("Open in New Tab", systemImage: "plus.square.on.square")
            }
            Button { editing = .renameBookmark(bookmark) } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button { editing = .move(bookmark) } label: {
                Label("Move to Folder…", systemImage: "folder")
            }
            Button { Pasteboard.copy(bookmark.url.string) } label: {
                Label("Copy Address", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) { store.send(.deleteBookmark(id: bookmark.id)) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// A folder's right-click / long-press menu.
struct BookmarkFolderMenu: View {
    let store: StoreOf<BrowserFeature>
    let folder: BookmarkFolder
    @Binding var editing: BookmarkEdit?

    var body: some View {
        Button { editing = .renameFolder(folder) } label: {
            Label("Rename", systemImage: "pencil")
        }
        #if os(macOS)
        // On iPhone a subfolder is made from inside the folder; the Mac's tree has no inside.
        Button { editing = .newFolder(parentID: folder.id) } label: {
            Label("New Folder Inside", systemImage: "folder.badge.plus")
        }
        #endif
        Button(role: .destructive) { store.send(.deleteFolder(id: folder.id)) } label: {
            Label("Delete Folder", systemImage: "trash")
        }
    }
}

/// What the user asked to change about their bookmarks: each opens the matching alert or sheet.
enum BookmarkEdit: Identifiable, Equatable {
    case newFolder(parentID: UUID?)
    case renameFolder(BookmarkFolder)
    case renameBookmark(Bookmark)
    case move(Bookmark)

    var id: String {
        switch self {
        case let .newFolder(parent): "new-\(parent?.uuidString ?? "top")"
        case let .renameFolder(folder): "folder-\(folder.id)"
        case let .renameBookmark(bookmark): "bookmark-\(bookmark.id)"
        case let .move(bookmark): "move-\(bookmark.id)"
        }
    }

    /// The name the alert's field starts with.
    var initialName: String {
        switch self {
        case .newFolder, .move: ""
        case let .renameFolder(folder): folder.name
        case let .renameBookmark(bookmark): bookmark.title
        }
    }
}

/// Presents what a `BookmarkEdit` asks for: the New Folder and Rename alerts, and the Move sheet.
struct BookmarkEditor: ViewModifier {
    let store: StoreOf<BrowserFeature>
    @Binding var editing: BookmarkEdit?
    @State private var name = ""

    private var isNewFolder: Bool {
        if case .newFolder = editing { true } else { false }
    }

    private var isRenaming: Bool {
        switch editing {
        case .renameFolder, .renameBookmark: true
        default: false
        }
    }

    private var moving: Binding<Bookmark?> {
        Binding(
            get: { if case let .move(bookmark) = editing { bookmark } else { nil } },
            set: { if $0 == nil { editing = nil } })
    }

    private func presented(_ shown: Bool) -> Binding<Bool> {
        Binding(get: { shown }, set: { if !$0 { editing = nil } })
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: editing) { _, edit in name = edit?.initialName ?? "" }
            .alert("New Folder", isPresented: presented(isNewFolder)) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { editing = nil }
                Button("Create") {
                    if case let .newFolder(parentID) = editing {
                        store.send(.createFolder(name: name, parentID: parentID))
                    }
                    editing = nil
                }
            }
            .alert("Rename", isPresented: presented(isRenaming)) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { editing = nil }
                Button("Save") {
                    switch editing {
                    case let .renameFolder(folder)?: store.send(.renameFolder(id: folder.id, name: name))
                    case let .renameBookmark(bookmark)?: store.send(.renameBookmark(id: bookmark.id, title: name))
                    default: break
                    }
                    editing = nil
                }
            }
            .sheet(item: moving) { bookmark in
                NavigationStack {
                    FolderPicker(store: store, selection: Binding(
                        get: { bookmark.folderID },
                        set: { store.send(.moveBookmark(id: bookmark.id, folderID: $0)); editing = nil }))
                        .navigationTitle("Move “\(bookmark.title)”")
                        .inlineNavigationTitle()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } }
                        }
                }
                .presentationDetents([.medium, .large])
                .macSheetFrame()
            }
    }
}

/// Every folder as a tree, plus the top level; picking one sets `selection`.
struct FolderPicker: View {
    let store: StoreOf<BrowserFeature>
    @Binding var selection: UUID?

    var body: some View {
        List { FolderPickerRows(store: store, selection: $selection) }
    }
}

/// `FolderPicker`'s rows, for embedding in a Form section.
struct FolderPickerRows: View {
    let store: StoreOf<BrowserFeature>
    @Binding var selection: UUID?

    var body: some View {
        choice(nil, name: "Bookmarks (top level)", depth: 0)
        ForEach(flattened(parent: nil, depth: 1), id: \.0.id) { folder, depth in
            choice(folder.id, name: folder.name, depth: depth)
        }
    }

    private func flattened(parent: UUID?, depth: Int) -> [(BookmarkFolder, Int)] {
        store.state.folders(in: parent).flatMap { folder in
            [(folder, depth)] + flattened(parent: folder.id, depth: depth + 1)
        }
    }

    private func choice(_ id: UUID?, name: String, depth: Int) -> some View {
        Button {
            selection = id
        } label: {
            HStack {
                Image(systemName: id == nil ? "bookmark" : "folder")
                    .foregroundStyle(.secondary)
                Text(name).foregroundStyle(.primary)
                Spacer()
                if selection == id {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .padding(.leading, CGFloat(max(0, depth - 1)) * 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Safari-style "Add Bookmark": edit the title, pick a folder.
struct AddBookmarkSheet: View {
    let store: StoreOf<BrowserFeature>
    let url: NomadURL
    @State var title: String
    @State private var folderID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    Text(url.string)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Section("Folder") {
                    FolderPickerRows(store: store, selection: $folderID)
                }
            }
            .scrollingFormStyle()
            .navigationTitle("Add Bookmark")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.send(.addBookmark(title: title, url: url, folderID: folderID))
                        dismiss()
                    }
                }
            }
        }
        .macSheetFrame(minWidth: 440, minHeight: 420)
    }
}
