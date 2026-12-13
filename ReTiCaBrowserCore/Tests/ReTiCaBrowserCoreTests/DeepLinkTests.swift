import ComposableArchitecture
import Foundation
import Testing
@testable import ReTiCaBrowserCore

// The promise: a Reticulum link I tap opens that page in a new tab, and my other tabs are
// still there.
//
// What these tests run: the real `NomadURL` parser and the real `BrowserFeature` reducer, with
// the saved session, the clock and the UUIDs faked. A "link" here is a `URL` sent as `.openURL`.
//
// What they do not model:
//   - iOS itself. Whether iOS hands a tapped link to this app (the registration in Info.plist),
//     and the order it delivers `.onOpenURL` and `.task` on a cold launch, are only checked by
//     hand on the simulator. Both orders are covered below, since the order isn't guaranteed.
//   - The network. A load stops at "looking for a path"; no page is fetched.
//   - How another app builds the URL. Links are built with `URL(string:)`, which is what
//     SwiftUI's `openURL` and Safari do, but a sender that pre-mangles a link isn't covered.
//
// Scenario matrix. "new tab" = a tab is added after the existing ones, selected, loading the
// address, on the Browse screen. "nothing" = the state is exactly what it was.
//
//   Link                                        | Warm     | Cold, link first      | Cold, link second
//   --------------------------------------------+----------+-----------------------+------------------
//   scheme: nomadnetwork / nomadnet / reticulum  | new tab  | new tab, saved kept   | new tab, saved kept
//           / rns / reticabrwsr                  |          | (nomadnetwork only; the scheme is gone by then)
//   scheme in upper case                         | new tab  | same code path as warm (parser only)
//   scheme not claimed (https, lxmf, mailto)     | nothing  | nothing               | none: iOS never delivers it
//   `scheme://addr` and `scheme:addr`            | new tab  | parser only           | parser only
//   bare hash / `hash:` / `hash:/path`           | new tab  | parser only           | parser only
//   colon dropped: `hash/path`, `hash/`          | new tab  | parser only           | parser only
//   `nomadnetwork.node@hash`, `nnn@hash`         | new tab  | parser only           | parser only
//   `` `k=v|k2=v2 `` (literal and %-encoded)      | new tab, vars sent | parser only | parser only
//   hash of 31 / 33 characters, non-hex          | nothing  | nothing               | none: same guard
//   relative (`:/page/x.mu`), empty, `lxmf@`     | nothing  | none: same guard      | none: same guard
//   percent-encoding of non-text bytes (`%ff`)   | nothing  | none: same guard      | none: same guard
//   a stray percent sign (`%zz`)                 | new tab, the path as written (parser only)
//   `/file/` path                                | new tab showing the "not supported" message
//   page already cached                          | new tab showing the page, no load
//   on another screen / tab switcher open        | new tab, Browse screen, switcher closed
//   fresh install (nothing saved)                | n/a: warm means restored | blank tab + link tab, no STRUDEL | STRUDEL tab + link tab
//
// Guards on cost: one link adds exactly one tab and one load; a rejected link changes nothing,
// including the saved session.
//
// Not covered: `?query` and `#fragment` are passed through as part of the path; the same link
// delivered twice opens two tabs.

private let deepLinkHashHex = "00112233445566778899aabbccddeeff"
/// One character short of a hash, and one over.
private let shortHashHex = "00112233445566778899aabbccddeef"
private let longHashHex = "00112233445566778899aabbccddeeff0"

struct DeepLinkParsingTests {
    var hash: Data { Data(hex: deepLinkHashHex)! }

    func link(_ string: String) throws -> URL { try #require(URL(string: string)) }

    @Test(arguments: ["nomadnetwork", "nomadnet", "reticulum", "rns", "reticabrwsr", "NomadNetwork", "NomadNet",
                      "Reticulum", "RNS"])
    func everyClaimedSchemeOpensTheAddress(scheme: String) throws {
        let target = try NomadURL.parse(deepLink: link("\(scheme)://\(deepLinkHashHex):/page/about.mu")).get()
        #expect(target.url == NomadURL(destinationHash: hash, path: "/page/about.mu"))
        #expect(target.vars.isEmpty)
    }

    @Test(arguments: ["https", "lxmf", "mailto", "nomadnetworks", "nomad", "reticulums", "rn"])
    func anUnclaimedSchemeIsRejected(scheme: String) throws {
        let result = NomadURL.parse(deepLink: try link("\(scheme)://\(deepLinkHashHex):/page/about.mu"))
        #expect(result == .failure(.unsupported("\(scheme): links")))
    }

    @Test(arguments: [
        ("nomadnetwork://\(deepLinkHashHex)", "/page/index.mu"),
        ("nomadnetwork:\(deepLinkHashHex)", "/page/index.mu"),
        ("nomadnetwork://\(deepLinkHashHex):", "/page/index.mu"),
        ("nomadnetwork://\(deepLinkHashHex):/page/a.mu", "/page/a.mu"),
        ("nomadnetwork:\(deepLinkHashHex):/page/a.mu", "/page/a.mu"),
        ("rns://nomadnetwork.node@\(deepLinkHashHex):/page/a.mu", "/page/a.mu"),
        ("rns://nnn@\(deepLinkHashHex)", "/page/index.mu"),
        ("reticabrwsr://\(deepLinkHashHex):/page/with%20space.mu", "/page/with space.mu"),
        ("reticabrwsr://\(deepLinkHashHex):/file/notes.txt", "/file/notes.txt"),
        // Foundation escapes a percent sign that does not start an escape, so it comes back as written.
        ("nomadnetwork://\(deepLinkHashHex):/page/%zz.mu", "/page/%zz.mu"),
    ])
    func everyAbsoluteAddressFormIsAccepted(string: String, path: String) throws {
        let target = try NomadURL.parse(deepLink: link(string)).get()
        #expect(target.url == NomadURL(destinationHash: hash, path: path))
    }

    /// Foundation drops the colon after the hash (an empty port, to a URL) whenever it re-encodes
    /// a link, so the same address also arrives with the path starting at the first slash.
    @Test(arguments: [
        ("nomadnetwork://\(deepLinkHashHex)/page/a.mu", "/page/a.mu"),
        ("nomadnetwork:\(deepLinkHashHex)/page/a.mu", "/page/a.mu"),
        ("rns://nnn@\(deepLinkHashHex)/page/a.mu", "/page/a.mu"),
        ("nomadnetwork://\(deepLinkHashHex)/page/a:b.mu", "/page/a:b.mu"),
        ("nomadnetwork://\(deepLinkHashHex):/page/a/b:c.mu", "/page/a/b:c.mu"),
        ("nomadnetwork://\(deepLinkHashHex)/", "/page/index.mu"),
        ("reticabrwsr://\(deepLinkHashHex):/page/with space.mu", "/page/with space.mu"),
    ])
    func theColonAfterTheHashIsOptional(string: String, path: String) throws {
        let target = try NomadURL.parse(deepLink: link(string)).get()
        #expect(target.url == NomadURL(destinationHash: hash, path: path))
        #expect(target.vars.isEmpty)
    }

    @Test(arguments: [
        ("nomadnetwork://\(deepLinkHashHex)%60q=a/b", ["q": "a/b"]),
        ("nomadnetwork://\(deepLinkHashHex)/%60q=a:b", ["q": "a:b"]),
    ])
    func varsWithoutAPathKeepTheirSlashesAndColons(string: String, vars: [String: String]) throws {
        let target = try NomadURL.parse(deepLink: link(string)).get()
        #expect(target.url == NomadURL(destinationHash: hash, path: NomadURL.defaultPath))
        #expect(target.vars == vars)
    }

    @Test(arguments: [
        "nomadnetwork://\(deepLinkHashHex):/page/q.mu`user=bob|n=2",
        "nomadnetwork://\(deepLinkHashHex):/page/q.mu%60user=bob%7Cn=2",
        "nomadnetwork:\(deepLinkHashHex):/page/q.mu%60user%3Dbob%7Cn%3D2",
        "nomadnetwork://\(deepLinkHashHex)/page/q.mu%60user=bob%7Cn=2",
    ])
    func varsSurviveTheTripThroughAURL(string: String) throws {
        let target = try NomadURL.parse(deepLink: link(string)).get()
        #expect(target.url.path == "/page/q.mu")
        #expect(target.vars == ["user": "bob", "n": "2"])
    }

    @Test(arguments: [
        "nomadnetwork://\(shortHashHex)",                 // 31 characters
        "nomadnetwork://\(longHashHex)",                              // 33 characters
        "nomadnetwork://zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",          // not hex
        "nomadnetwork://:/page/x.mu",                                   // relative: no node to be relative to
        "nomadnetwork://",
        "nomadnetwork:",
        "nomadnetwork://\(deepLinkHashHex):/page/%ff.mu",                       // decodes to bytes that are not text
        "nomadnetwork:///page/x.mu",                                    // a path and no node
        "nomadnetwork://\(shortHashHex)/page/a.mu",
        "nomadnetwork://\(longHashHex)/page/a.mu",
    ])
    func aLinkThatIsNotAnAddressIsMalformed(string: String) throws {
        #expect(NomadURL.parse(deepLink: try link(string)) == .failure(.malformed))
    }

    @Test func anLXMFAddressIsRejectedWhateverTheScheme() throws {
        #expect(NomadURL.parse(deepLink: try link("rns://lxmf@\(deepLinkHashHex)")) == .failure(.unsupported("LXMF addresses")))
    }

    /// iOS only delivers the schemes in the app's Info.plist, and the parser only accepts the ones
    /// in `deepLinkSchemes`. A scheme in one list and not the other is a link that does nothing.
    @Test func theSchemesRegisteredWithIOSAreTheOnesTheParserAccepts() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("ReTiCaBrowser/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let types = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
        let registered = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(Set(registered) == NomadURL.deepLinkSchemes)
        #expect(registered.count == NomadURL.deepLinkSchemes.count)
    }
}

@MainActor
struct DeepLinkScenarioTests {
    let node = Data(hex: deepLinkHashHex)!
    func url(_ path: String) -> NomadURL { NomadURL(destinationHash: node, path: path) }
    func link(_ string: String) -> URL { URL(string: string)! }

    /// Two saved tabs, the second selected, each with a page so a wiped tab is noticed.
    var twoSavedTabs: SavedSession {
        SavedSession(
            tabs: [
                .init(id: UUID(101), addressText: url("/page/a.mu").string, url: url("/page/a.mu"),
                      markup: ">Alpha", back: [url("/page/index.mu")], forward: []),
                .init(id: UUID(102), addressText: url("/page/b.mu").string, url: url("/page/b.mu"),
                      markup: ">Beta", back: [], forward: []),
            ],
            selectedTabID: UUID(102))
    }

    func makeStore(saved: SavedSession, configure: (inout BrowserFeature.State) -> Void = { _ in })
        -> TestStoreOf<BrowserFeature> {
        var state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [] }
        state.$savedSession.withLock { $0 = saved }
        configure(&state)
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date.now = Date(timeIntervalSince1970: 1_000)
        }
        store.exhaustivity = .off
        return store
    }

    // MARK: Warm

    @Test(arguments: ["nomadnetwork", "nomadnet", "reticulum", "rns", "reticabrwsr"])
    func aLinkOpensItsPageInANewTabBesideTheOthers(scheme: String) async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.task)
        await store.send(.openURL(link("\(scheme)://\(deepLinkHashHex):/page/new.mu")))

        #expect(store.state.tabs.count == 3)
        #expect(Array(store.state.tabs.ids.prefix(2)) == [UUID(101), UUID(102)])
        #expect(store.state.selectedTabID == store.state.tabs.last?.id)
        #expect(store.state.current.load?.url == url("/page/new.mu"))
        #expect(store.state.current.load?.phase == .findingPath)
        #expect(store.state.current.addressText == url("/page/new.mu").string)
        // The tabs that were open still show their pages.
        #expect(store.state.tabs[id: UUID(101)]?.page?.url == url("/page/a.mu"))
        #expect(store.state.tabs[id: UUID(102)]?.page?.url == url("/page/b.mu"))
        // Cost: one load, for the new tab only.
        #expect(store.state.tabs.filter { $0.load != nil }.count == 1)
        await store.receive(\.endpoint.requestPath)
    }

    @Test func aLinkBringsTheBrowseScreenForwardAndClosesTheTabSwitcher() async {
        let store = makeStore(saved: twoSavedTabs) { state in
            state.tab = .bookmarks
            state.isShowingTabs = true
        }
        await store.send(.task)
        await store.send(.openURL(link("rns://\(deepLinkHashHex)")))
        #expect(store.state.tab == .browser)
        #expect(store.state.isShowingTabs == false)
        #expect(store.state.current.load?.url == url(NomadURL.defaultPath))
    }

    @Test func aLinksVarsAreSentWithTheRequest() async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.task)
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/q.mu%60user=bob")))
        #expect(store.state.current.load?.url == url("/page/q.mu"))
        #expect(store.state.current.load?.requestData == FormState.encode(["var_user": "bob"]))
    }

    @Test func aLinkToACachedPageShowsItWithoutLoading() async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.task)
        await store.send(.binding(.set(\.cache, [url("/page/new.mu"): CachedPage(markup: ">Cached",
                                                                             expires: Date(timeIntervalSince1970: 1_000_000))])))
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/new.mu")))
        #expect(store.state.tabs.count == 3)
        #expect(store.state.current.page?.url == url("/page/new.mu"))
        #expect(store.state.current.page?.markup == ">Cached")
        #expect(store.state.current.load == nil)
    }

    @Test func aLinkToAFileOpensATabThatSaysFilesAreNotSupported() async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.task)
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/file/notes.txt")))
        #expect(store.state.tabs.count == 3)
        #expect(store.state.current.error == "File downloads aren't supported yet.")
        #expect(store.state.current.load == nil)
    }

    @Test(arguments: [
        "https://\(deepLinkHashHex):/page/new.mu",
        "nomadnetwork://\(shortHashHex)",
        "nomadnetwork://\(longHashHex)",
        "nomadnetwork://:/page/x.mu",
        "nomadnetwork://",
        "rns://lxmf@\(deepLinkHashHex)",
        "nomadnetwork://\(deepLinkHashHex):/page/%ff.mu",
    ])
    func aLinkThatIsNotAnAddressChangesNothing(string: String) async {
        let store = makeStore(saved: twoSavedTabs) { $0.tab = .bookmarks }
        await store.send(.task)
        let before = store.state
        await store.send(.openURL(link(string)))
        await store.finish(timeout: .seconds(1))
        #expect(store.state == before)
    }

    // MARK: Cold launch

    @Test func aLinkThatLaunchesTheAppBeforeTheSessionIsRestoredKeepsTheSavedTabs() async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/new.mu")))

        #expect(Array(store.state.tabs.ids.prefix(2)) == [UUID(101), UUID(102)])
        #expect(store.state.tabs.count == 3)
        #expect(store.state.tabs[id: UUID(101)]?.page?.markup == ">Alpha")
        #expect(store.state.tabs[id: UUID(101)]?.back == [url("/page/index.mu")])
        #expect(store.state.tabs[id: UUID(102)]?.page?.markup == ">Beta")
        let opened = store.state.selectedTabID
        #expect(opened == store.state.tabs.last?.id)
        #expect(store.state.current.load?.url == url("/page/new.mu"))

        // The launch then finishes: nothing is restored over the link's tab.
        await store.send(.task)
        #expect(store.state.tabs.count == 3)
        #expect(store.state.selectedTabID == opened)
        #expect(store.state.current.load?.url == url("/page/new.mu"))
        // And what is saved for next launch has all three tabs.
        #expect(store.state.savedSession.tabs.map(\.id) == store.state.tabs.ids.elements)
        #expect(store.state.savedSession.tabs.first?.markup == ">Alpha")
    }

    @Test func aLinkThatArrivesJustAfterLaunchKeepsTheSavedTabs() async {
        let store = makeStore(saved: twoSavedTabs)
        await store.send(.task)
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/new.mu")))
        #expect(Array(store.state.tabs.ids.prefix(2)) == [UUID(101), UUID(102)])
        #expect(store.state.tabs.count == 3)
        #expect(store.state.current.load?.url == url("/page/new.mu"))
        #expect(store.state.savedSession.tabs.map(\.id) == store.state.tabs.ids.elements)
    }

    @Test func aRejectedLinkAtLaunchLeavesTheSavedSessionToBeRestored() async {
        let store = makeStore(saved: twoSavedTabs)
        let before = store.state
        await store.send(.openURL(link("nomadnetwork://not-an-address")))
        #expect(store.state == before)
        #expect(store.state.savedSession == twoSavedTabs)
        await store.send(.task)
        #expect(store.state.tabs.ids == [UUID(101), UUID(102)])
        #expect(store.state.selectedTabID == UUID(102))
    }

    @Test func aLinkThatLaunchesAFreshInstallOpensBesideTheBlankTabWithoutStrudel() async {
        let store = makeStore(saved: SavedSession())
        let blank = store.state.selectedTabID
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/new.mu")))
        await store.send(.task)
        #expect(store.state.tabs.count == 2)
        #expect(store.state.tabs.first?.id == blank)
        #expect(store.state.tabs[id: blank]?.load == nil)
        #expect(store.state.tabs[id: blank]?.page == nil)
        #expect(store.state.current.load?.url == url("/page/new.mu"))
    }

    @Test func aLinkJustAfterAFreshInstallLaunchesOpensBesideStrudel() async {
        let store = makeStore(saved: SavedSession())
        let first = store.state.selectedTabID
        await store.send(.task)
        await store.send(.openURL(link("nomadnetwork://\(deepLinkHashHex):/page/new.mu")))
        #expect(store.state.tabs.count == 2)
        #expect(store.state.tabs[id: first]?.load?.url == DefaultPages.strudel)
        #expect(store.state.current.load?.url == url("/page/new.mu"))
    }
}
