import ComposableArchitecture
import Foundation
import Testing
@testable import ReTiCaBrowserCore

@MainActor
struct BookmarkFolderTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!
    func url(_ path: String) -> NomadURL { NomadURL(destinationHash: node, path: path) }

    func makeStore(_ configure: (inout BrowserFeature.State) -> Void = { _ in }) -> TestStoreOf<BrowserFeature> {
        var state = BrowserFeature.State()
        // Start from no bookmarks rather than a fresh install's STRUDEL default.
        state.$bookmarks.withLock { $0 = [] }
        configure(&state)
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
        }
        store.exhaustivity = .off
        return store
    }

    @Test func bookmarkGoesIntoTheChosenFolder() async {
        let store = makeStore()
        await store.send(.createFolder(name: "  News ", parentID: nil))
        let folder = store.state.bookmarkFolders[0]
        #expect(folder.name == "News")
        await store.send(.addBookmark(title: "Front", url: url("/page/a.mu"), folderID: folder.id))
        #expect(store.state.bookmarks(in: folder.id).map(\.title) == ["Front"])
        #expect(store.state.bookmarks(in: nil).isEmpty)
    }

    @Test func bookmarkForAMissingFolderGoesToTheTopLevel() async {
        let store = makeStore()
        await store.send(.addBookmark(title: "x", url: url("/page/a.mu"), folderID: UUID(77)))
        #expect(store.state.bookmarks.first?.folderID == nil)
    }

    @Test func blankBookmarkTitleFallsBackToTheAddress() async {
        let store = makeStore()
        await store.send(.addBookmark(title: "   ", url: url("/page/a.mu"), folderID: nil))
        #expect(store.state.bookmarks.first?.title == url("/page/a.mu").string)
    }

    @Test func deletingAFolderMovesItsContentsUpALevel() async {
        let a = BookmarkFolder(id: UUID(10), name: "A")
        let b = BookmarkFolder(id: UUID(11), name: "B", parentID: a.id)
        let c = BookmarkFolder(id: UUID(12), name: "C", parentID: b.id)
        let store = makeStore { state in
            state.$bookmarkFolders.withLock { $0 = [a, b, c] }
            state.$bookmarks.withLock { $0 = [Bookmark(id: UUID(20), title: "in B", url: self.url("/b"), folderID: b.id)] }
        }
        await store.send(.deleteFolder(id: b.id))
        #expect(store.state.bookmarkFolders.map(\.id) == [a.id, c.id])
        #expect(store.state.bookmarkFolders.first { $0.id == c.id }?.parentID == a.id)
        #expect(store.state.bookmarks.first?.folderID == a.id)
    }

    @Test func swipeDeleteUsesTheFoldersOwnOffsets() async {
        let folder = BookmarkFolder(id: UUID(10), name: "F")
        let store = makeStore { state in
            state.$bookmarkFolders.withLock { $0 = [folder] }
            state.$bookmarks.withLock {
                $0 = [Bookmark(id: UUID(1), title: "r1", url: self.url("/r1")),
                      Bookmark(id: UUID(2), title: "f1", url: self.url("/f1"), folderID: folder.id),
                      Bookmark(id: UUID(3), title: "f2", url: self.url("/f2"), folderID: folder.id)]
            }
        }
        await store.send(.deleteBookmarks(folderID: folder.id, [1]))
        #expect(store.state.bookmarks.map(\.title) == ["r1", "f1"])
    }

    @Test func reorderingStaysInsideTheFolder() async {
        let folder = BookmarkFolder(id: UUID(10), name: "F")
        let store = makeStore { state in
            state.$bookmarkFolders.withLock { $0 = [folder] }
            state.$bookmarks.withLock {
                $0 = [Bookmark(id: UUID(1), title: "r1", url: self.url("/r1")),
                      Bookmark(id: UUID(2), title: "f1", url: self.url("/f1"), folderID: folder.id),
                      Bookmark(id: UUID(3), title: "r2", url: self.url("/r2")),
                      Bookmark(id: UUID(4), title: "f2", url: self.url("/f2"), folderID: folder.id)]
            }
        }
        await store.send(.moveBookmarks(folderID: folder.id, [1], 0))
        #expect(store.state.bookmarks.map(\.title) == ["r1", "f2", "r2", "f1"])
    }

    @Test func movingABookmarkPutsItAtTheEndOfTheFolder() async {
        let folder = BookmarkFolder(id: UUID(10), name: "F")
        let store = makeStore { state in
            state.$bookmarkFolders.withLock { $0 = [folder] }
            state.$bookmarks.withLock {
                $0 = [Bookmark(id: UUID(1), title: "a", url: self.url("/a")),
                      Bookmark(id: UUID(2), title: "f", url: self.url("/f"), folderID: folder.id),
                      Bookmark(id: UUID(3), title: "b", url: self.url("/b"))]
            }
        }
        await store.send(.moveBookmark(id: UUID(1), folderID: folder.id))
        #expect(store.state.bookmarks(in: folder.id).map(\.title) == ["f", "a"])
        #expect(store.state.bookmarks(in: nil).map(\.title) == ["b"])
    }

    @Test func renamesIgnoreBlankNames() async {
        let folder = BookmarkFolder(id: UUID(10), name: "F")
        let store = makeStore { state in
            state.$bookmarkFolders.withLock { $0 = [folder] }
            state.$bookmarks.withLock { $0 = [Bookmark(id: UUID(1), title: "a", url: self.url("/a"))] }
        }
        await store.send(.renameBookmark(id: UUID(1), title: " b "))
        await store.send(.renameBookmark(id: UUID(1), title: "  "))
        await store.send(.renameFolder(id: folder.id, name: "G"))
        await store.send(.renameFolder(id: folder.id, name: ""))
        #expect(store.state.bookmarks[0].title == "b")
        #expect(store.state.bookmarkFolders[0].name == "G")
    }

    @Test func foldersSortByNameAndShowTheirPath() async {
        let store = makeStore()
        await store.send(.createFolder(name: "Zed", parentID: nil))
        await store.send(.createFolder(name: "alpha", parentID: nil))
        await store.send(.createFolder(name: "", parentID: nil))
        #expect(store.state.folders(in: nil).map(\.name) == ["alpha", "Zed"])
        let zed = store.state.folders(in: nil)[1]
        await store.send(.createFolder(name: "Inner", parentID: zed.id))
        let inner = store.state.folders(in: zed.id)[0]
        #expect(store.state.folderPath(inner.id) == "Zed / Inner")
    }

    @Test func bookmarksSavedBeforeFoldersStillDecode() throws {
        let json = #"[{"id":"00000000-0000-0000-0000-000000000001","title":"Old","url":{"destinationHash":"ABEiM0RVZneImaq7zN3u/w==","path":"/page/index.mu"}}]"#
        let decoded = try JSONDecoder().decode([Bookmark].self, from: Data(json.utf8))
        #expect(decoded.first?.title == "Old")
        #expect(decoded.first?.folderID == nil)
        #expect(decoded.first?.url.destinationHash == node)
    }
}

@MainActor
struct SessionTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!
    func url(_ path: String) -> NomadURL { NomadURL(destinationHash: node, path: path) }

    func makeStore(saved: SavedSession) -> TestStoreOf<BrowserFeature> {
        let state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [] }
        state.$savedSession.withLock { $0 = saved }
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date.now = Date(timeIntervalSince1970: 1_000)
        }
        store.exhaustivity = .off
        return store
    }

    @Test func launchRestoresTabsWithTheirPagesAndHistory() async {
        let saved = SavedSession(
            tabs: [
                .init(id: UUID(1), addressText: url("/page/a.mu").string, url: url("/page/a.mu"),
                      markup: ">Alpha\n`<q`hi>", back: [url("/page/index.mu")], forward: []),
                .init(id: UUID(2), addressText: "typed", url: nil, markup: nil, back: [], forward: [url("/page/z.mu")]),
            ],
            selectedTabID: UUID(2))
        let store = makeStore(saved: saved)
        await store.send(.task)
        #expect(store.state.tabs.ids == [UUID(1), UUID(2)])
        #expect(store.state.selectedTabID == UUID(2))
        let first = store.state.tabs[id: UUID(1)]
        #expect(first?.page?.url == url("/page/a.mu"))
        #expect(first?.page?.document == MicronParser.parse(">Alpha\n`<q`hi>"))
        #expect(first?.form.text == ["q": "hi"])
        #expect(first?.back == [url("/page/index.mu")])
        #expect(store.state.title(of: first!) == "Alpha")
        #expect(store.state.current.page == nil)
        #expect(store.state.current.addressText == "typed")
        #expect(store.state.current.forward == [url("/page/z.mu")])
        // Nothing went to the network.
        #expect(store.state.tabs.allSatisfy { $0.load == nil })
    }

    @Test func unknownSelectedTabFallsBackToTheFirst() async {
        let saved = SavedSession(tabs: [.init(id: UUID(1), addressText: "", url: nil, markup: nil, back: [], forward: [])],
                                 selectedTabID: UUID(9))
        let store = makeStore(saved: saved)
        await store.send(.task)
        #expect(store.state.selectedTabID == UUID(1))
    }

    @Test func nothingSavedLeavesTheFreshTab() async {
        let store = makeStore(saved: SavedSession())
        let fresh = store.state.selectedTabID
        await store.send(.task)
        #expect(store.state.tabs.ids == [fresh])
    }

    @Test func changesAreSavedOnceRestored() async {
        let store = makeStore(saved: SavedSession())
        await store.send(.task)
        await store.send(.newTabTapped)
        #expect(store.state.savedSession.tabs.map(\.id) == store.state.tabs.ids.elements)
        #expect(store.state.savedSession.selectedTabID == store.state.selectedTabID)
    }

    @Test func nothingIsSavedOverTheSessionBeforeItIsRestored() async {
        let saved = SavedSession(tabs: [.init(id: UUID(1), addressText: "keep", url: nil, markup: nil, back: [], forward: [])],
                                 selectedTabID: UUID(1))
        let store = makeStore(saved: saved)
        await store.send(.newTabTapped)
        #expect(store.state.savedSession == saved)
    }

    @Test func savedPagesIncludeTheirMarkup() async {
        let store = makeStore(saved: SavedSession())
        await store.send(.task)
        await store.send(.binding(.set(\.cache, [url("/page/a.mu"): CachedPage(markup: "`!hello",
                                                                           expires: Date(timeIntervalSince1970: 1_000_000))])))
        await store.send(.open(url("/page/a.mu")))
        let tab = store.state.savedSession.tabs.first { $0.id == store.state.selectedTabID }
        #expect(tab?.url == url("/page/a.mu"))
        #expect(tab?.markup == "`!hello")
    }
}
