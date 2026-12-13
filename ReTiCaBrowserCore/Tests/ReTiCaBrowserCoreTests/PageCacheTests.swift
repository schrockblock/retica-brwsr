import ComposableArchitecture
import Foundation
import ReTiCA
import Testing
@testable import ReTiCaBrowserCore

// The promise: a page I come back to is the copy I already have for as long as the node said it
// may be, and a fresh one after that. Reload always fetches. A form I submit is never answered
// from a copy.
//
// These tests run the real `BrowserFeature` reducer with the link faked: a page "arrives" as a
// `.responseReceived` delegate action. The same promise is run against a real node endpoint in
// `NodeScenarioTests`, whose header holds the whole scenario matrix and what isn't modelled.
//
// The dimensions varied here, with their values taken from the code:
//   - the header (`PageCache.lifetime`): absent, 0, positive, negative, not a number, not on the
//     first line, and each spelling Python's `int()` accepts or refuses;
//   - how I come back (`Load.Navigation`): push, back, forward, reload;
//   - the page's age against its lifetime: one second short, exactly at, one second past;
//   - whether the request carries data: none, link variables.

struct CacheHeaderTests {
    static let twelveHours = 12 * 60 * 60

    @Test(arguments: [
        // No header: NomadNet's default.
        ("", twelveHours),
        (">Posts", twelveHours),
        // The header, as rns-blog sends it.
        ("#!c=0\n>Dashboard", 0),
        ("#!c=300\n>Posts", 300),
        ("#!c=1\n>Posts", 1),
        ("#!c=300", 300),
        ("#!c=300\r\n>Posts", 300),
        ("#!c=300\n#!c=0\n>Posts", 300),
        // What Python's int() accepts.
        ("#!c= 300 \n>Posts", 300),
        ("#!c=+5\n", 5),
        ("#!c=-5\n", -5),
        ("#!c=007\n", 7),
        ("#!c=3_00\n", 300),
        ("#!c=٣٠٠\n", 300),
        ("#!c=99999999999999999999999\n", Int.max),
        ("#!c=-99999999999999999999999\n", Int.min),
        // What it refuses: the default stays.
        ("#!c=\n>Posts", twelveHours),
        ("#!c=abc\n", twelveHours),
        ("#!c=1.5\n", twelveHours),
        ("#!c=1e3\n", twelveHours),
        ("#!c=0x10\n", twelveHours),
        ("#!c=12h\n", twelveHours),
        ("#!c=3 0\n", twelveHours),
        ("#!c=3__00\n", twelveHours),
        ("#!c=_300\n", twelveHours),
        ("#!c=300_\n", twelveHours),
        ("#!c=--5\n", twelveHours),
        ("#!c=+\n", twelveHours),
        ("#!c=- 5\n", twelveHours),
        // Only the very first bytes of the page count.
        (" #!c=0\n>Posts", twelveHours),
        ("\n#!c=0\n>Posts", twelveHours),
        ("#!bg=000\n#!c=0\n>Posts", twelveHours),
        ("#!C=0\n>Posts", twelveHours),
        ("#! c=0\n>Posts", twelveHours),
    ])
    func theHeaderSetsHowLongAPageMayBeKept(markup: String, seconds: Int) {
        #expect(PageCache.lifetime(of: markup) == seconds)
    }

    @Test func theHeaderLineIsNotShownOnThePage() {
        #expect(MicronParser.parse("#!c=300\nPosts").plainText == "Posts")
    }
}

@MainActor
@Suite(.serialized)
struct CacheScenarioTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!
    let otherNode = Data(hex: "ffeeddccbbaa99887766554433221100")!
    let linkID = Data(repeating: 0xAB, count: 16)
    /// The moment every scenario's page is fetched or checked against.
    static let now = Date(timeIntervalSince1970: 1_000)

    var posts: NomadURL { NomadURL(destinationHash: node, path: "/page/posts.mu") }
    var about: NomadURL { NomadURL(destinationHash: node, path: "/page/about.mu") }

    func response(_ markup: String) -> BrowserFeature.Action {
        .endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]),
                                              data: MsgPack.encode(.bin(Data(markup.utf8))))))
    }

    /// A tab whose request for `url` is on the wire.
    func requesting(_ url: NomadURL, navigation: BrowserFeature.Load.Navigation = .push,
                    data: Data = Data()) -> BrowserFeature.State {
        var state = BrowserFeature.State()
        state.current.load = BrowserFeature.Load(id: UUID(0), url: url, requestData: data, navigation: navigation,
                                                 phase: .requesting, linkID: linkID)
        state.activeLinks[node] = linkID
        state.busyLinks = [linkID]
        return state
    }

    func showing(_ url: NomadURL, markup: String, in state: inout BrowserFeature.State) {
        state.current.page = BrowserFeature.Page(url: url, markup: markup, document: MicronParser.parse(markup))
    }

    func makeStore(_ state: BrowserFeature.State, now: Date = CacheScenarioTests.now)
        -> (TestStore<BrowserFeature.State, BrowserFeature.Action>, LockIsolated<[Sent]>) {
        let log = LockIsolated<[Sent]>([])
        let store = TestStore(initialState: state) { RecordedBrowser(log: log) } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date.now = now
        }
        store.exhaustivity = .off
        return (store, log)
    }

    // MARK: - Storing

    /// nil = not kept at all.
    @Test(arguments: [
        (">Posts", 12 * 60 * 60),
        ("#!c=300\n>Posts", 300),
        ("#!c=1\n>Posts", 1),
        ("#!c=junk\n>Posts", 12 * 60 * 60),
        ("#!c=0\n>Dashboard", nil),
        ("#!c=-1\n>Dashboard", nil),
    ] as [(String, Int?)])
    func aFetchedPageIsKeptForAsLongAsItsHeaderSays(markup: String, seconds: Int?) async {
        let (store, _) = makeStore(requesting(posts))
        await store.send(response(markup))
        #expect(store.state.current.page?.markup == markup)
        let expected = seconds.map {
            CachedPage(markup: markup, expires: Self.now.addingTimeInterval(TimeInterval($0)))
        }
        #expect(store.state.cache[posts] == expected)
    }

    @Test func aPageThatSaysNotToCacheReplacesTheCopyAlreadyKept() async {
        // Two tabs can be on the same address: one has shown (and cached) it while the other's
        // request is still out.
        var state = requesting(posts)
        state.cache[posts] = CachedPage(markup: ">Old", expires: Self.now.addingTimeInterval(600))
        let (store, _) = makeStore(state)
        await store.send(response("#!c=0\n>New"))
        #expect(store.state.cache[posts] == nil)
        #expect(store.state.current.page?.markup == "#!c=0\n>New")
    }

    @Test func aNewerCopyReplacesTheOlderOneAndItsExpiry() async {
        var state = requesting(posts)
        state.cache[posts] = CachedPage(markup: ">Old", expires: Self.now.addingTimeInterval(5))
        let (store, _) = makeStore(state)
        await store.send(response("#!c=300\n>New"))
        #expect(store.state.cache[posts] == CachedPage(markup: "#!c=300\n>New",
                                                       expires: Self.now.addingTimeInterval(300)))
    }

    /// Cost: the cache only lives in memory, so what has expired must not pile up.
    @Test func expiredCopiesAreDroppedWhenAPageIsStored() async {
        let expired = NomadURL(destinationHash: otherNode, path: "/page/expired.mu")
        let lastSecond = NomadURL(destinationHash: otherNode, path: "/page/last-second.mu")
        let fresh = NomadURL(destinationHash: otherNode, path: "/page/fresh.mu")
        var state = requesting(posts)
        state.cache[expired] = CachedPage(markup: "a", expires: Self.now.addingTimeInterval(-1))
        state.cache[lastSecond] = CachedPage(markup: "b", expires: Self.now)
        state.cache[fresh] = CachedPage(markup: "c", expires: Self.now.addingTimeInterval(1))
        let (store, _) = makeStore(state)
        await store.send(response(">Posts"))
        #expect(Set(store.state.cache.keys) == [lastSecond, fresh, posts])
    }

    // MARK: - Coming back

    nonisolated static let waysBack: [BrowserFeature.Load.Navigation] = [.push, .back, .forward]
    /// Seconds between the check and the copy's expiry: before it, exactly at it, after it.
    nonisolated static let ages: [TimeInterval] = [-1, 0, 1]

    @Test(arguments: waysBack, ages)
    func comingBackShowsTheKeptCopyUntilItExpiresThenFetches(navigation: BrowserFeature.Load.Navigation,
                                                              age: TimeInterval) async {
        var state = BrowserFeature.State()
        showing(about, markup: ">About", in: &state)
        state.cache[posts] = CachedPage(markup: ">Posts (kept)", expires: Self.now)
        let action: BrowserFeature.Action
        switch navigation {
        case .push:
            action = .open(posts)
        case .back:
            state.current.back = [posts]
            action = .backTapped
        case .forward:
            state.current.forward = [posts]
            action = .forwardTapped
        case .reload:
            Issue.record("reload has its own scenario")
            return
        }
        let (store, log) = makeStore(state, now: Self.now.addingTimeInterval(age))
        await store.send(action)

        if age <= 0 {
            #expect(store.state.current.page?.markup == ">Posts (kept)")
            #expect(store.state.current.page?.url == posts)
            #expect(store.state.current.load == nil)
            // Cost: a page served from the cache asks the network for nothing.
            #expect(log.value == [])
            #expect(store.state.cache[posts] != nil)
        } else {
            // Still on the page I was on, and loading the one I asked for.
            #expect(store.state.current.page?.url == about)
            #expect(store.state.current.load?.url == posts)
            #expect(store.state.current.load?.navigation == navigation)
            #expect(store.state.cache[posts] == nil)
            #expect(log.value == [.requestPath(node)])
        }
    }

    @Test(arguments: [BrowserFeature.Load.Navigation.back, .forward])
    func historyIsKeptWhenAnExpiredPageIsRefetched(navigation: BrowserFeature.Load.Navigation) async {
        var state = requesting(posts, navigation: navigation)
        showing(about, markup: ">About", in: &state)
        if navigation == .back { state.current.back = [posts] } else { state.current.forward = [posts] }
        let (store, _) = makeStore(state)
        await store.send(response(">Posts"))
        #expect(store.state.current.page?.url == posts)
        #expect(store.state.current.back == (navigation == .back ? [] : [about]))
        #expect(store.state.current.forward == (navigation == .back ? [about] : []))
    }

    @Test func reloadFetchesEvenWhenTheKeptCopyIsFresh() async {
        var state = BrowserFeature.State()
        showing(posts, markup: ">Posts (kept)", in: &state)
        state.cache[posts] = CachedPage(markup: ">Posts (kept)", expires: Self.now.addingTimeInterval(10_000))
        let (store, log) = makeStore(state)
        await store.send(.reloadTapped)
        #expect(store.state.current.load?.url == posts)
        #expect(store.state.current.load?.navigation == .reload)
        #expect(log.value == [.requestPath(node)])
        // The copy is gone at once: another tab opening the address meanwhile fetches too.
        #expect(store.state.cache[posts] == nil)
    }

    // MARK: - Requests carrying data

    @Test func aRequestCarryingDataIsNotAnsweredFromTheKeptCopy() async {
        var state = BrowserFeature.State()
        showing(about, markup: ">About", in: &state)
        let kept = CachedPage(markup: ">Posts (kept)", expires: Self.now.addingTimeInterval(10_000))
        state.cache[posts] = kept
        let (store, log) = makeStore(state)
        await store.send(.linkTapped(MicronLink(target: ":/page/posts.mu", fields: ["tag=news"])))
        #expect(store.state.current.page?.url == about)
        #expect(store.state.current.load?.url == posts)
        #expect(store.state.current.load?.requestData == FormState.encode(["var_tag": "news"]))
        #expect(log.value == [.requestPath(node)])
        // The plain address's copy is untouched: it is still the answer to a plain visit.
        #expect(store.state.cache[posts] == kept)
    }

    @Test func theAnswerToARequestCarryingDataIsNotKept() async {
        let kept = CachedPage(markup: ">Posts (kept)", expires: Self.now.addingTimeInterval(10_000))
        var state = requesting(posts, data: FormState.encode(["var_tag": "news"]))
        state.cache[posts] = kept
        let (store, _) = makeStore(state)
        await store.send(response(">Posts tagged news"))
        #expect(store.state.current.page?.markup == ">Posts tagged news")
        #expect(store.state.cache == [posts: kept])
    }
}
