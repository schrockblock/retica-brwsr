import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAKeychain
import Testing
@testable import ReTiCaBrowserCore

// The promise: a node learns who I am only when I turned that on for it, and then it knows
// before it answers my first request. My identity is made the first time I use it, not before,
// and a Keychain that can't answer is never papered over with a new one.
//
// These tests run the real `BrowserFeature` reducer and the real `IdentityKeychain` rules over
// an in-memory Keychain, with the link faked: a link "comes up" as a `.linkEstablished` delegate
// action, and what the browser then asks its endpoint for is recorded in order. The same promise
// is run against a real node endpoint in `NodeScenarioTests`, whose header holds the whole
// scenario matrix and what isn't modelled.
//
// The dimensions varied here, with their values taken from the code:
//   - the setting for the node (`identifyNodes`): off, on, on for a different node only;
//   - the identity (`IdentityClient.Status`): absent, loaded, unavailable (the Keychain can't be
//     read, or can't be written), and absent in memory but made since by another app;
//   - what is waiting on the link when the setting changes (`Load.Phase` and request data):
//     nothing, a page being shown, a request in flight, a form in flight, a queued tab, a tab
//     still connecting;
//   - the direction of the change: off to on, on to off, and no change.

@MainActor
@Suite(.serialized)
struct IdentifyTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!
    let otherNode = Data(hex: "ffeeddccbbaa99887766554433221100")!
    let linkID = Data(repeating: 0xAB, count: 16)
    static let now = Date(timeIntervalSince1970: 1_000)

    var author: NomadURL { NomadURL(destinationHash: node, path: "/page/author.mu") }
    var posts: NomadURL { NomadURL(destinationHash: node, path: "/page/posts.mu") }
    var elsewhere: NomadURL { NomadURL(destinationHash: otherNode, path: "/page/index.mu") }

    /// A state with the per-node setting written out, so nothing is inherited.
    func state(identifying nodes: Set<Data>) -> BrowserFeature.State {
        let state = BrowserFeature.State()
        state.$identifyNodes.withLock { $0 = nodes }
        state.$interfaces.withLock { $0 = [] }
        let blank = SavedSession.Tab(id: state.selectedTabID, addressText: "", url: nil, markup: nil,
                                     back: [], forward: [])
        state.$savedSession.withLock { $0 = SavedSession(tabs: [blank], selectedTabID: blank.id) }
        return state
    }

    func load(_ url: NomadURL, _ phase: BrowserFeature.Load.Phase, link: Data? = nil, data: Data = Data(),
              id: Int = 0) -> BrowserFeature.Load {
        BrowserFeature.Load(id: UUID(id), url: url, requestData: data, navigation: .push, phase: phase, linkID: link)
    }

    func makeStore(_ state: BrowserFeature.State, keychain: InMemoryKeychain)
        -> (TestStore<BrowserFeature.State, BrowserFeature.Action>, LockIsolated<[Sent]>) {
        let log = LockIsolated<[Sent]>([])
        let store = TestStore(initialState: state) { RecordedBrowser(log: log) } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date.now = Self.now
            $0.identityClient = .keychain(ops: keychain.ops)
        }
        store.exhaustivity = .off
        return (store, log)
    }

    func established() -> BrowserFeature.Action {
        .endpoint(.delegate(.linkEstablished(linkID: linkID, destinationHash: node)))
    }

    // MARK: - When a link comes up

    @Test func withTheSettingOnIdentifyGoesOutBeforeTheFirstRequest() async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [node])
        state.identity = .loaded(me)
        state.current.load = load(author, .connecting)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(established())
        #expect(log.value == [
            .identify(link: linkID, identity: me.hash),
            .request(link: linkID, path: "/page/author.mu", data: Data()),
        ])
        #expect(store.state.current.load?.phase == .requesting)
    }

    /// Off for this node: with no node chosen at all, and with only another node chosen.
    @Test(arguments: [false, true])
    func aNodeWithTheSettingOffIsNeverIdentifiedTo(onForAnotherNode: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: onForAnotherNode ? [otherNode] : [])
        state.identity = .loaded(me)
        state.current.load = load(author, .connecting)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(established())
        #expect(log.value == [.request(link: linkID, path: "/page/author.mu", data: Data())])
    }

    @Test func oneIdentifyServesEveryTabWaitingOnTheLink() async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [node])
        state.identity = .loaded(me)
        state.current.load = load(author, .connecting)
        var second = BrowserTab(id: UUID(99))
        second.load = load(posts, .connecting, id: 98)
        state.tabs.append(second)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(established())
        #expect(log.value == [
            .identify(link: linkID, identity: me.hash),
            .request(link: linkID, path: "/page/author.mu", data: Data()),
        ])
        // The second tab's request follows on the same, already identified, link.
        await store.send(.endpoint(.delegate(.responseReceived(
            linkID: linkID, requestID: Data([1]), data: MsgPack.encode(.bin(Data(">Dashboard".utf8)))))))
        #expect(log.value.filter(\.isIdentify).count == 1)
        #expect(log.value.last == .request(link: linkID, path: "/page/posts.mu", data: Data()))
    }

    @Test func anIdentityMadeSinceLaunchIsUsed() async throws {
        // Launch found no identity; another app made the shared one before this link came up.
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [node])
        state.identity = .absent
        state.current.load = load(author, .connecting)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(established())
        #expect(log.value.first == .identify(link: linkID, identity: me.hash))
        #expect(log.value.count == 2)
        #expect(store.state.identity == .loaded(me))
        #expect(keychain.addCount == 1)
    }

    /// The setting is on but there is no identity to show: asking anonymously would get the
    /// very page identify was turned on to get past, so nothing is asked at all.
    @Test(arguments: [false, true], [1, 2])
    func withTheSettingOnAndNoIdentityNothingIsRequested(keychainLockedNow: Bool, tabsWaiting: Int) async {
        let keychain = InMemoryKeychain()
        if keychainLockedNow { keychain.failRead(at: IdentityClient.location, status: keychainLocked) }
        var state = state(identifying: [node])
        state.current.load = load(author, .connecting)
        let first = state.selectedTabID
        var waiting = [first]
        if tabsWaiting == 2 {
            var second = BrowserTab(id: UUID(99))
            second.load = load(posts, .connecting, id: 98)
            state.tabs.append(second)
            waiting.append(second.id)
        }
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(established())

        #expect(log.value == [.closeLink(linkID)])
        for id in waiting {
            #expect(store.state.tabs[id: id]?.load == nil)
            let error = store.state.tabs[id: id]?.error ?? ""
            #expect(error.hasPrefix("Identify is on for this node, but your identity isn't available, so nothing was requested."))
            #expect(error.contains(keychainLockedNow ? "The keychain could not be read" : "This device has no identity yet"))
        }
        #expect(store.state.activeLinks.isEmpty)
        #expect(store.state.busyLinks.isEmpty)
        // Nothing was made to get past the problem, and the setting is still the user's.
        #expect(keychain.addCount == 0)
        #expect(keychain.item(at: IdentityClient.location) == nil)
        #expect(store.state.identifyNodes == [node])
    }

    // MARK: - Turning the setting on and off

    @Test func turningIdentifyOnForTheFirstTimeMakesTheIdentityOnce() async throws {
        let keychain = InMemoryKeychain()
        let (store, _) = makeStore(state(identifying: []), keychain: keychain)
        await store.send(.setIdentify(node: node, on: true))
        let me = try #require(store.state.identity.identity)
        #expect(store.state.identifyNodes == [node])
        #expect(keychain.addCount == 1)
        // It is in the Keychain, where the next launch (and the user's other apps) will find it.
        #expect(IdentityClient.keychain(ops: keychain.ops).load() == .loaded(me))

        await store.send(.setIdentify(node: otherNode, on: true))
        #expect(store.state.identifyNodes == [node, otherNode])
        #expect(store.state.identity == .loaded(me))
        #expect(keychain.addCount == 1)
    }

    /// The identity already exists: known since launch, or made by another app after it.
    @Test(arguments: [true, false])
    func turningIdentifyOnUsesTheIdentityAlreadyThere(knownSinceLaunch: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [])
        state.identity = knownSinceLaunch ? .loaded(me) : .absent
        let (store, _) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: true))
        #expect(store.state.identity == .loaded(me))
        #expect(store.state.identifyNodes == [node])
        #expect(keychain.addCount == 1)
    }

    /// The Keychain can't be read (device locked), or can't be written.
    @Test(arguments: [true, false])
    func aKeychainFailureLeavesTheSettingOffAndSaysWhy(readFails: Bool) async {
        let keychain = InMemoryKeychain()
        if readFails {
            keychain.failRead(at: IdentityClient.location, status: keychainLocked)
        } else {
            keychain.failAdd(at: IdentityClient.location, status: keychainLocked)
        }
        var state = state(identifying: [])
        state.activeLinks[node] = linkID
        let kept = CachedPage(markup: ">Posts", expires: Self.now.addingTimeInterval(600))
        state.cache[posts] = kept
        state.current.page = BrowserFeature.Page(url: posts, markup: ">Posts", document: MicronParser.parse(">Posts"))
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: true))

        #expect(store.state.identifyNodes == [])
        #expect(store.state.identifiesToCurrentNode == false)
        let error = store.state.current.error ?? ""
        #expect(error.hasPrefix("Identify wasn't turned on, because your identity isn't available."))
        #expect(error.contains(readFails ? "The keychain could not be read" : "could not be saved to the keychain"))
        // Nothing else moved: the link, the page and its kept copy are as they were.
        #expect(log.value == [])
        #expect(store.state.activeLinks == [node: linkID])
        #expect(store.state.cache == [posts: kept])
        #expect(store.state.current.load == nil)
        #expect(keychain.item(at: IdentityClient.location) == nil)
        if readFails { #expect(keychain.addCount == 0) }
    }

    @Test(arguments: [true, false])
    func settingIdentifyToWhatItAlreadyIsChangesNothing(on: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: on ? [node] : [])
        state.identity = .loaded(me)
        state.activeLinks[node] = linkID
        let kept = CachedPage(markup: ">Posts", expires: Self.now.addingTimeInterval(600))
        state.cache[posts] = kept
        state.current.page = BrowserFeature.Page(url: posts, markup: ">Posts", document: MicronParser.parse(">Posts"))
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: on))
        #expect(log.value == [])
        #expect(store.state.activeLinks == [node: linkID])
        #expect(store.state.cache == [posts: kept])
        #expect(store.state.current.load == nil)
        #expect(store.state.identifyNodes == (on ? [node] : []))
    }

    /// What a node serves can depend on who asks, so a change in either direction starts over:
    /// kept copies of its pages go, the link goes, and the page being shown is fetched again.
    @Test(arguments: [true, false])
    func changingTheSettingStartsOverWithThatNode(turningOn: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: turningOn ? [otherNode] : [node, otherNode])
        state.identity = .loaded(me)
        state.activeLinks = [node: linkID, otherNode: Data(repeating: 0xCD, count: 16)]
        let otherKept = CachedPage(markup: ">Elsewhere", expires: Self.now.addingTimeInterval(600))
        state.cache = [
            posts: CachedPage(markup: ">Posts", expires: Self.now.addingTimeInterval(600)),
            author: CachedPage(markup: ">Not recognised", expires: Self.now.addingTimeInterval(600)),
            elsewhere: otherKept,
        ]
        state.current.page = BrowserFeature.Page(url: author, markup: ">Not recognised",
                                                 document: MicronParser.parse(">Not recognised"))
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: turningOn))

        #expect(store.state.identifyNodes == (turningOn ? [node, otherNode] : [otherNode]))
        #expect(store.state.identifiesToCurrentNode == turningOn)
        #expect(store.state.cache == [elsewhere: otherKept])
        #expect(store.state.activeLinks == [otherNode: Data(repeating: 0xCD, count: 16)])
        #expect(store.state.current.load?.url == author)
        #expect(store.state.current.load?.navigation == .reload)
        // Cost: one link closed, one fetch started, and the other node is left alone.
        #expect(log.value == [.closeLink(linkID), .requestPath(node)])
        #expect(keychain.addCount == 1)
    }

    @Test func changingTheSettingForANodeNotOnScreenReloadsNothing() async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [])
        state.identity = .loaded(me)
        state.activeLinks[node] = linkID
        state.current.page = BrowserFeature.Page(url: elsewhere, markup: ">Elsewhere",
                                                 document: MicronParser.parse(">Elsewhere"))
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: true))
        #expect(log.value == [.closeLink(linkID)])
        #expect(store.state.current.load == nil)
        #expect(store.state.current.page?.url == elsewhere)
    }

    /// A request already out when the setting changes. A plain page request is sent again over
    /// the fresh link; a submitted form is not (it may already have been acted on), and says so.
    /// A tab queued behind either had sent nothing, and goes again.
    @Test(arguments: [false, true])
    func loadsWaitingOnTheClosedLinkStartAgainExceptASubmittedForm(formInFlight: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: [])
        state.identity = .loaded(me)
        state.activeLinks[node] = linkID
        state.busyLinks = [linkID]
        let form = FormState.encode(["field_body": "First line\nSecond line"])
        state.current.load = load(author, .requesting, link: linkID, data: formInFlight ? form : Data())
        let first = state.selectedTabID
        var second = BrowserTab(id: UUID(99))
        second.load = load(posts, .queued, link: linkID, id: 98)
        state.tabs.append(second)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: true))

        #expect(log.value.first == .closeLink(linkID))
        #expect(log.value.filter(\.isRequest).isEmpty)
        #expect(store.state.busyLinks.isEmpty)
        #expect(store.state.activeLinks[node] == nil)
        // The queued tab starts again from the top, with no error.
        #expect(store.state.tabs[id: second.id]?.load?.phase == .findingPath)
        #expect(store.state.tabs[id: second.id]?.load?.linkID == nil)
        #expect(store.state.tabs[id: second.id]?.error == nil)
        if formInFlight {
            #expect(store.state.tabs[id: first]?.load == nil)
            #expect(store.state.tabs[id: first]?.error ==
                "The connection was restarted to change the identify setting before the node answered. Submit the form again if it didn't go through.")
        } else {
            #expect(store.state.tabs[id: first]?.load?.phase == .findingPath)
            #expect(store.state.tabs[id: first]?.load?.linkID == nil)
            #expect(store.state.tabs[id: first]?.error == nil)
        }
    }

    /// The setting is read when the link comes up, so a change made while it is still coming
    /// up counts.
    @Test(arguments: [true, false])
    func aChangeMadeWhileConnectingAppliesToThatLink(turningOn: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        var state = state(identifying: turningOn ? [] : [node])
        state.identity = .loaded(me)
        state.current.load = load(author, .connecting)
        let (store, log) = makeStore(state, keychain: keychain)
        await store.send(.setIdentify(node: node, on: turningOn))
        #expect(log.value == [])
        #expect(store.state.current.load?.phase == .connecting)
        await store.send(established())
        let request = Sent.request(link: linkID, path: "/page/author.mu", data: Data())
        #expect(log.value == (turningOn ? [.identify(link: linkID, identity: me.hash), request] : [request]))
    }

    // MARK: - The identity itself

    @Test(arguments: [false, true])
    func launchReadsTheIdentityAndNeverMakesOne(alreadyThere: Bool) async throws {
        let keychain: InMemoryKeychain
        var expected = IdentityClient.Status.absent
        if alreadyThere {
            let (seeded, me) = try keychainWithAnIdentity()
            keychain = seeded
            expected = .loaded(me)
        } else {
            keychain = InMemoryKeychain()
        }
        let (store, log) = makeStore(state(identifying: [node]), keychain: keychain)
        await store.send(.task)
        #expect(store.state.identity == expected)
        #expect(keychain.addCount == (alreadyThere ? 1 : 0))
        #expect(log.value == [])
    }

    @Test func createIdentityMakesOneOnlyWhenThereIsNone() async throws {
        let keychain = InMemoryKeychain()
        let (store, _) = makeStore(state(identifying: []), keychain: keychain)
        await store.send(.createIdentityTapped)
        let me = try #require(store.state.identity.identity)
        #expect(keychain.addCount == 1)
        #expect(IdentityClient.keychain(ops: keychain.ops).load() == .loaded(me))
        await store.send(.createIdentityTapped)
        #expect(store.state.identity == .loaded(me))
        #expect(keychain.addCount == 1)
        // Making an identity turns nothing on.
        #expect(store.state.identifyNodes == [])
    }

    @Test func createIdentityDoesNotMakeOneWhenTheKeychainCannotBeRead() async {
        let keychain = InMemoryKeychain()
        keychain.failRead(at: IdentityClient.location, status: keychainLocked)
        let (store, _) = makeStore(state(identifying: []), keychain: keychain)
        await store.send(.createIdentityTapped)
        guard case let .unavailable(reason) = store.state.identity else {
            Issue.record("expected the identity to be unavailable, got \(store.state.identity)")
            return
        }
        #expect(reason.contains("The keychain could not be read"))
        #expect(keychain.addCount == 0)
        #expect(keychain.item(at: IdentityClient.location) == nil)
    }

    /// The Keychain was locked at launch. Trying again, or coming back to the app, reads it.
    @Test(arguments: [false, true])
    func anIdentityThatCouldNotBeReadIsReadAgainLater(byComingBackToTheApp: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        keychain.failRead(at: IdentityClient.location, status: keychainLocked)
        let (store, _) = makeStore(state(identifying: []), keychain: keychain)
        await store.send(.task)
        guard case .unavailable = store.state.identity else {
            Issue.record("expected the identity to be unavailable, got \(store.state.identity)")
            return
        }
        keychain.clearFailures()
        await store.send(byComingBackToTheApp ? .becameActive : .reloadIdentity)
        #expect(store.state.identity == .loaded(me))
        #expect(keychain.addCount == 1)
    }

    // MARK: - What the toggle shows

    @Test func theToggleIsForTheNodeTheSelectedTabIsOn() async {
        var state = state(identifying: [node])
        // A blank tab is on no node.
        #expect(state.currentNode == nil)
        #expect(state.identifiesToCurrentNode == false)
        // A page being shown.
        state.current.page = BrowserFeature.Page(url: elsewhere, markup: "", document: MicronParser.parse(""))
        #expect(state.currentNode == otherNode)
        #expect(state.identifiesToCurrentNode == false)
        // A page being loaded wins over the one still on screen.
        state.current.load = load(author, .connecting)
        #expect(state.currentNode == node)
        #expect(state.identifiesToCurrentNode == true)
    }
}
