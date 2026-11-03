import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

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

    @State private var newFolderName = ""
    @State private var isNamingNewFolder = false
    @State private var renaming: RenameTarget?
    @State private var renameText = ""
    @State private var moving: Bookmark?

    private enum RenameTarget: Identifiable {
        case folder(BookmarkFolder)
        case bookmark(Bookmark)
        var id: UUID {
            switch self {
            case let .folder(f): f.id
            case let .bookmark(b): b.id
            }
        }
    }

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
                    Text(folderID == nil
                         ? "Choose Add Bookmark from the ⋯ menu while viewing a page to save it here."
                         : "Move bookmarks here from their ⋯ menu, or add them from a page.")
                }
            } else {
                List {
                    if !folders.isEmpty {
                        Section {
                            ForEach(folders) { folder in
                                NavigationLink(value: folder.id) {
                                    Label(folder.name, systemImage: "folder")
                                }
                                .contextMenu {
                                    Button { startRename(.folder(folder), text: folder.name) } label: {
                                        Label("Rename", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) { store.send(.deleteFolder(id: folder.id)) } label: {
                                        Label("Delete Folder", systemImage: "trash")
                                    }
                                }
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
                            row(bookmark)
                        }
                        .onDelete { store.send(.deleteBookmarks(folderID: folderID, $0)) }
                        .onMove { store.send(.moveBookmarks(folderID: folderID, $0, $1)) }
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newFolderName = ""
                    isNamingNewFolder = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("New Folder")
            }
            if !bookmarks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
        }
        .alert("New Folder", isPresented: $isNamingNewFolder) {
            TextField("Name", text: $newFolderName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { store.send(.createFolder(name: newFolderName, parentID: folderID)) }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                switch renaming {
                case let .folder(folder)?: store.send(.renameFolder(id: folder.id, name: renameText))
                case let .bookmark(bookmark)?: store.send(.renameBookmark(id: bookmark.id, title: renameText))
                case nil: break
                }
                renaming = nil
            }
        }
        .sheet(item: $moving) { bookmark in
            NavigationStack {
                FolderPicker(store: store, selection: Binding(
                    get: { bookmark.folderID },
                    set: { store.send(.moveBookmark(id: bookmark.id, folderID: $0)); moving = nil }))
                    .navigationTitle("Move “\(bookmark.title)”")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { moving = nil } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func row(_ bookmark: Bookmark) -> some View {
        Button {
            store.send(.open(bookmark.url))
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.title)
                    .foregroundStyle(.primary)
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
        .contextMenu {
            Button { store.send(.openInNewTab(bookmark.url)) } label: {
                Label("Open in New Tab", systemImage: "plus.square.on.square")
            }
            Button { startRename(.bookmark(bookmark), text: bookmark.title) } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button { moving = bookmark } label: {
                Label("Move to Folder…", systemImage: "folder")
            }
            Button(role: .destructive) { store.send(.deleteBookmark(id: bookmark.id)) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func startRename(_ target: RenameTarget, text: String) {
        renameText = text
        renaming = target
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
            .navigationTitle("Add Bookmark")
            .navigationBarTitleDisplayMode(.inline)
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
    }
}
