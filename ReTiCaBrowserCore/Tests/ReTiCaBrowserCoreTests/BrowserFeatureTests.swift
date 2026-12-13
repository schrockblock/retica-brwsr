import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCANode
import ReTiCATransport
import Testing
@testable import ReTiCaBrowserCore

@MainActor
struct BrowserFeatureTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!
    let linkID = Data(repeating: 0xAB, count: 16)
    let loadID = UUID(0)

    var index: NomadURL { NomadURL(destinationHash: node) }
    var about: NomadURL { NomadURL(destinationHash: node, path: "/page/about.mu") }

    func page(_ markup: String) -> Data { MsgPack.encode(.bin(Data(markup.utf8))) }

    func requesting(_ url: NomadURL, navigation: BrowserFeature.Load.Navigation = .push,
                    data: Data = Data()) -> BrowserFeature.State {
        var state = BrowserFeature.State()
        state.current.load = BrowserFeature.Load(id: loadID, url: url, requestData: data, navigation: navigation,
                                                 phase: .requesting, linkID: linkID)
        state.activeLinks[node] = linkID
        state.busyLinks = [linkID]
        return state
    }

    func makeStore(_ state: BrowserFeature.State) -> TestStoreOf<BrowserFeature> {
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date.now = Date(timeIntervalSince1970: 1_000)
        }
        store.exhaustivity = .off
        return store
    }

    @Test func responseShowsThePageAndCachesIt() async {
        let store = makeStore(requesting(index))
        let markup = ">Welcome\n`[About`:/page/about.mu]"
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]),
                                                               data: page(markup))))) {
            $0.current.load = nil
            $0.current.page = BrowserFeature.Page(url: self.index, markup: markup,
                                                  document: MicronParser.parse(markup))
            // No cache header: kept for NomadNet's default 12 hours from now (1 000).
            $0.cache[self.index] = CachedPage(markup: markup,
                                              expires: Date(timeIntervalSince1970: 1_000 + 12 * 60 * 60))
            $0.busyLinks = []
        }
        #expect(store.state.pageTitle == "Welcome")
        #expect(store.state.current.back.isEmpty)
    }

    @Test func formSubmissionsAreNotCached() async {
        let store = makeStore(requesting(index, data: FormState.encode(["field_q": "x"])))
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]), data: page("r")))))
        #expect(store.state.cache.isEmpty)
        #expect(store.state.current.page?.markup == "r")
    }

    @Test func responseOnAnotherLinkIsIgnored() async {
        let store = makeStore(requesting(index))
        await store.send(.endpoint(.delegate(.responseReceived(linkID: Data(repeating: 1, count: 16),
                                                               requestID: Data([1]), data: page("x")))))
        #expect(store.state.current.page == nil)
        #expect(store.state.current.load != nil)
    }

    @Test func unreadableResponseFails() async {
        let store = makeStore(requesting(index))
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]),
                                                               data: MsgPack.encode(.null)))))
        #expect(store.state.current.load == nil)
        #expect(store.state.current.error == "The node sent an empty or unreadable response.")
    }

    @Test func requestFailureShowsAnError() async {
        let store = makeStore(requesting(index))
        await store.send(.endpoint(.delegate(.requestFailed(linkID: linkID, requestID: Data([1])))))
        #expect(store.state.current.load == nil)
        #expect(store.state.current.error == "The node didn't answer the page request.")
        #expect(store.state.busyLinks.isEmpty)
    }

    @Test func linkClosingMidRequestFailsAndForgetsTheLink() async {
        let store = makeStore(requesting(index))
        await store.send(.endpoint(.delegate(.linkClosed(linkID: linkID, reason: .timedOut))))
        #expect(store.state.activeLinks.isEmpty)
        #expect(store.state.busyLinks.isEmpty)
        #expect(store.state.current.error != nil)
    }

    @Test func progressTracksTheReceivingResource() async {
        let store = makeStore(requesting(index))
        await store.send(.endpoint(.delegate(.resourceProgress(linkID: linkID, resourceHash: Data([2]), role: .receiver,
                                                               bytesDone: 50, bytesTotal: 200, segment: 1, segments: 1))))
        #expect(store.state.current.load?.phase == .receiving(0.25))
    }

    @Test func linkEstablishedSendsTheRequest() async {
        var state = BrowserFeature.State()
        state.current.load = BrowserFeature.Load(id: loadID, url: about, requestData: Data(), navigation: .push,
                                                 phase: .connecting)
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.linkEstablished(linkID: linkID, destinationHash: node)))) {
            $0.activeLinks[self.node] = self.linkID
            $0.busyLinks = [self.linkID]
            $0.current.load?.phase = .requesting
            $0.current.load?.linkID = self.linkID
        }
        await store.receive(\.endpoint.sendRequestOverLink)
    }

    @Test func unknownNodeAsksForAPathThenTimesOut() async {
        let clock = TestClock()
        let store = TestStore(initialState: BrowserFeature.State()) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = clock
        }
        store.exhaustivity = .off
        await store.send(.open(index)) {
            $0.current.load = BrowserFeature.Load(id: UUID(0), url: self.index, requestData: Data(), navigation: .push,
                                                  phase: .findingPath)
        }
        await store.receive(\.endpoint.requestPath)
        await clock.advance(by: BrowserFeature.pathTimeout)
        await store.receive(\.pathTimedOut)
        #expect(store.state.current.load == nil)
        #expect(store.state.current.error?.hasPrefix("No path") == true)
    }

    @Test func backUsesTheCacheAndForwardReturns() async {
        var state = BrowserFeature.State()
        state.current.page = BrowserFeature.Page(url: about, markup: "about", document: MicronParser.parse("about"))
        state.current.back = [index]
        state.cache[index] = CachedPage(markup: "home", expires: Date(timeIntervalSince1970: 1_000_000))
        let store = makeStore(state)
        await store.send(.backTapped)
        #expect(store.state.current.page?.url == index)
        #expect(store.state.current.back.isEmpty)
        #expect(store.state.current.forward == [about])
        #expect(store.state.current.load == nil)
    }

    @Test func linkTapResolvesRelativeToTheCurrentNode() async {
        var state = BrowserFeature.State()
        state.current.page = BrowserFeature.Page(url: index, markup: "", document: MicronParser.parse(""))
        state.cache[about] = CachedPage(markup: "about", expires: Date(timeIntervalSince1970: 1_000_000))
        let store = makeStore(state)
        await store.send(.linkTapped(MicronLink(target: ":/page/about.mu")))
        #expect(store.state.current.page?.url == about)
        #expect(store.state.current.back == [index])
    }

    @Test func unsupportedLinkShowsAnError() async {
        let store = makeStore(BrowserFeature.State())
        await store.send(.linkTapped(MicronLink(target: "lxmf@00112233445566778899aabbccddeeff")))
        #expect(store.state.current.error == "LXMF addresses aren't supported yet.")
    }

    @Test func fileLinksAreRefused() async {
        let store = makeStore(BrowserFeature.State())
        await store.send(.open(NomadURL(destinationHash: node, path: "/file/a.zip")))
        #expect(store.state.current.error == "File downloads aren't supported yet.")
        #expect(store.state.current.load == nil)
    }

    @Test func announcedNomadNetNodeIsDiscovered() async {
        let identity = Identity()
        let destination = Destination.hash(identityHash: identity.hash, appName: "nomadnetwork", aspects: ["node"])
        var state = BrowserFeature.State()
        state.endpoint.transport.learned[destination] = LearnedDestination(
            identity: identity, appData: Data("Test Node".utf8), ratchet: nil, interfaceID: InterfaceID("tcp"),
            hops: 3, nextHop: nil, announceEmitted: 0, learnedAt: Date())
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.pathLearned(destinationHash: destination, hops: 3))))
        #expect(store.state.discoveredNodes == [
            DiscoveredNode(destinationHash: destination, name: "Test Node", hops: 3,
                           lastHeard: Date(timeIntervalSince1970: 1_000)),
        ])
    }

    @Test func otherAnnouncesAreNotNodes() async {
        let identity = Identity()
        let destination = Destination.hash(identityHash: identity.hash, appName: "lxmf", aspects: ["delivery"])
        var state = BrowserFeature.State()
        state.endpoint.transport.learned[destination] = LearnedDestination(
            identity: identity, appData: nil, ratchet: nil, interfaceID: InterfaceID("tcp"),
            hops: 1, nextHop: nil, announceEmitted: 0, learnedAt: Date())
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.pathLearned(destinationHash: destination, hops: 1))))
        #expect(store.state.discoveredNodes.isEmpty)
    }

    @Test func bookmarkToggles() async {
        var state = BrowserFeature.State()
        state.$bookmarks.withLock { $0 = [] }
        state.current.page = BrowserFeature.Page(url: index, markup: ">Home", document: MicronParser.parse(">Home"))
        let store = makeStore(state)
        await store.send(.bookmarkTapped)
        #expect(store.state.bookmarks.map(\.title) == ["Home"])
        #expect(store.state.isBookmarked)
        await store.send(.bookmarkTapped)
        #expect(store.state.bookmarks.isEmpty)
    }

    @Test func pageBytesAcceptsBinAndString() {
        #expect(BrowserFeature.pageBytes(from: MsgPack.encode(.bin(Data([1, 2])))) == Data([1, 2]))
        #expect(BrowserFeature.pageBytes(from: MsgPack.encode(.string("hi"))) == Data("hi".utf8))
        #expect(BrowserFeature.pageBytes(from: MsgPack.encode(.null)) == nil)
    }

    // MARK: - Tabs

    @Test func newTabIsSelectedAndEmpty() async {
        var state = BrowserFeature.State()
        state.current.page = BrowserFeature.Page(url: index, markup: "x", document: MicronParser.parse("x"))
        let first = state.selectedTabID
        let store = makeStore(state)
        await store.send(.newTabTapped)
        #expect(store.state.tabs.count == 2)
        #expect(store.state.selectedTabID != first)
        #expect(store.state.current.page == nil)
        await store.send(.selectTab(first))
        #expect(store.state.current.page?.url == index)
    }

    @Test func openInNewTabKeepsTheOldTabsPage() async {
        var state = BrowserFeature.State()
        state.current.page = BrowserFeature.Page(url: index, markup: "home", document: MicronParser.parse("home"))
        state.cache[about] = CachedPage(markup: "about", expires: Date(timeIntervalSince1970: 1_000_000))
        let first = state.selectedTabID
        let store = makeStore(state)
        await store.send(.openInNewTab(about))
        #expect(store.state.current.page?.url == about)
        #expect(store.state.current.back.isEmpty)
        #expect(store.state.tabs[id: first]?.page?.url == index)
    }

    @Test func closingTheSelectedTabSelectsANeighbour() async {
        var state = BrowserFeature.State()
        let first = state.selectedTabID
        let second = BrowserTab(id: UUID(99))
        state.tabs.append(second)
        state.selectedTabID = second.id
        let store = makeStore(state)
        await store.send(.closeTab(second.id))
        #expect(store.state.tabs.ids == [first])
        #expect(store.state.selectedTabID == first)
    }

    @Test func closingTheLastTabLeavesAFreshOne() async {
        let state = BrowserFeature.State()
        let only = state.selectedTabID
        let store = makeStore(state)
        await store.send(.closeTab(only))
        #expect(store.state.tabs.count == 1)
        #expect(store.state.selectedTabID != only)
        #expect(store.state.tabs.ids.contains(store.state.selectedTabID))
    }

    @Test func secondTabOnABusyLinkQueuesThenGoesWhenTheFirstAnswers() async {
        var state = requesting(index)
        let first = state.selectedTabID
        var second = BrowserTab(id: UUID(99))
        second.load = BrowserFeature.Load(id: UUID(98), url: about, requestData: Data(), navigation: .push,
                                          phase: .queued, linkID: linkID)
        state.tabs.append(second)
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]), data: page("home")))))
        #expect(store.state.tabs[id: first]?.page?.markup == "home")
        #expect(store.state.tabs[id: second.id]?.load?.phase == .requesting)
        #expect(store.state.busyLinks == [linkID])
        await store.receive(\.endpoint.sendRequestOverLink)
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([2]), data: page("about")))))
        #expect(store.state.tabs[id: second.id]?.page?.markup == "about")
        #expect(store.state.tabs[id: first]?.page?.markup == "home")
        #expect(store.state.busyLinks.isEmpty)
    }

    @Test func oneLinkServesEveryTabConnectingToTheNode() async {
        var state = BrowserFeature.State()
        let first = state.selectedTabID
        state.current.load = BrowserFeature.Load(id: UUID(97), url: index, requestData: Data(), navigation: .push,
                                                 phase: .connecting)
        var second = BrowserTab(id: UUID(99))
        second.load = BrowserFeature.Load(id: UUID(98), url: about, requestData: Data(), navigation: .push,
                                          phase: .connecting)
        state.tabs.append(second)
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.linkEstablished(linkID: linkID, destinationHash: node))))
        #expect(store.state.tabs[id: first]?.load?.phase == .requesting)
        #expect(store.state.tabs[id: second.id]?.load?.phase == .queued)
        #expect(store.state.tabs[id: second.id]?.load?.linkID == linkID)
    }

    @Test func stoppedRequestStillHoldsTheLinkUntilItsAnswerArrives() async {
        var state = requesting(index)
        let first = state.selectedTabID
        var second = BrowserTab(id: UUID(99))
        second.load = BrowserFeature.Load(id: UUID(98), url: about, requestData: Data(), navigation: .push,
                                          phase: .queued, linkID: linkID)
        state.tabs.append(second)
        let store = makeStore(state)
        await store.send(.stopTapped)
        #expect(store.state.tabs[id: first]?.load == nil)
        #expect(store.state.tabs[id: second.id]?.load?.phase == .queued)
        // The stale answer is dropped rather than shown in the queued tab, which then goes.
        await store.send(.endpoint(.delegate(.responseReceived(linkID: linkID, requestID: Data([1]), data: page("stale")))))
        #expect(store.state.tabs[id: second.id]?.page == nil)
        #expect(store.state.tabs[id: second.id]?.load?.phase == .requesting)
    }

    @Test func linkClosingRequeuesWaitingTabs() async {
        var state = requesting(index)
        var second = BrowserTab(id: UUID(99))
        second.load = BrowserFeature.Load(id: UUID(98), url: about, requestData: Data(), navigation: .push,
                                          phase: .queued, linkID: linkID)
        state.tabs.append(second)
        let store = makeStore(state)
        await store.send(.endpoint(.delegate(.linkClosed(linkID: linkID, reason: .timedOut))))
        #expect(store.state.current.error != nil)
        #expect(store.state.tabs[id: second.id]?.error == nil)
        #expect(store.state.tabs[id: second.id]?.load?.phase == .findingPath)
    }
}
