import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAInterfaces
import ReTiCAKeychain
import ReTiCANode
import ReTiCATransport
import Testing
@testable import ReTiCaBrowserCore

// The promises, as a person using the browser would say them:
//
//   1. "A node knows who I am only if I turned that on for it, and then it knows before it
//      answers my first request."
//   2. "A page I come back to is the copy I have for as long as the node said, and a fresh one
//      after that. Reload always fetches."
//   3. "What I type into a form, line breaks and all, is what the node receives."
//
// What these tests run
//
// The real `BrowserFeature` (with its real `TransportEndpoint`: links, identify, requests,
// resources, encryption) on one side, and on the other a second real `TransportEndpoint` that
// serves pages the way a NomadNet node does: a `nomadnetwork.node` destination, a request handler
// per page path, and a responder that is handed the path, the request data and the identity the
// link was identified with. The two are joined by a fake socket that hands each side's bytes to
// the other in order. The identity comes from the real `IdentityKeychain` rules over an in-memory
// Keychain. The browser's wall clock is a value the scenario moves.
//
// What they do not model
//
//   - Real sockets, relays and multi-hop paths: the two ends are directly connected, nothing is
//     lost or reordered, and the node has announced before the browser asks for anything.
//   - Python RNS, NomadNet and rns-blog. The node here is this project's own Reticulum stack, so
//     agreement between the two implementations (the identify packet, the request format) is the
//     pod's interop suite's business. Nothing here has been checked against a real `.allowed`
//     page or against rns-blog, which does not exist yet.
//   - The iOS Keychain, its access group and the entitlement that grants it.
//   - Link-layer time. The links' clocks stand still (no keepalives, no timeouts) except in the
//     one scenario that advances the browser's to let a request time out.
//   - The screen. "Sees" means the selected tab's page text and error in the store's state, which
//     is what the views draw. Typing is the `.fieldChanged` action the text field sends.
//
// Scenario matrix
//
//   Identify (promise 1). Setting × identity × what the node does with it.
//
//   | Setting | Identity            | Node                     | Person sees           | Node sees                 | Scenario |
//   |---------|---------------------|--------------------------|-----------------------|---------------------------|----------|
//   | off     | none yet            | serves by identity       | "Not recognised"      | no identity, none made    | S1       |
//   | off→on  | none yet (made now) | serves by identity       | page fetched again    | fresh link, identity first| S1       |
//   | on      | in Keychain         | lists it as an author    | "Dashboard"           | identity on every request | S1, S4   |
//   | on→off  | in Keychain         | serves by identity       | "Not recognised"      | fresh link, no identity   | S1       |
//   | on      | in Keychain         | refuses others silently  | the members page      | identity                  | S3       |
//   | off     | in Keychain         | refuses others silently  | "didn't answer" error | nothing reaches the page  | S3       |
//   | on      | Keychain unreadable | serves by identity       | error, nothing loaded | no request at all         | S5       |
//   | on      | readable again      | lists it as an author    | "Dashboard"           | identity first            | S5       |
//   | on      | none yet, at a link | n/a: turning the setting on makes the identity, so this needs the Keychain |
//   |         |                     | item deleted afterwards; the reducer test `withTheSettingOnAndNoIdentity…`   |
//   |         |                     | covers it without a node.                                                    |
//   | off     | Keychain unreadable | none: with the setting off nothing on the link path reads the identity.      |
//   | on      | two tabs, one link  | lists it as an author    | both pages            | one identify, then both   | S4       |
//
//   Cache (promise 2). Header × age at the next visit.
//
//   | Header   | Age at next visit | Person sees        | Node sees        | Scenario |
//   |----------|-------------------|--------------------|------------------|----------|
//   | #!c=300  | 299 s, 300 s      | the copy           | nothing          | S2       |
//   | #!c=300  | 301 s             | a fresh page       | one request      | S2       |
//   | none     | 12 h              | the copy           | nothing          | S2       |
//   | none     | 12 h + 1 s        | a fresh page       | one request      | S2       |
//   | any      | reload, any age   | a fresh page       | one request      | S2       |
//   | #!c=0    | at once           | a fresh page       | one request      | S2b      |
//   | negative, not a number, back/forward: `PageCacheTests`, where the whole header table is. |
//
//   Forms (promise 3). Body size against what one link packet carries.
//
//   | Body                    | Travels as   | Node receives         | Scenario |
//   |-------------------------|--------------|-----------------------|----------|
//   | two lines               | one packet   | the text, with `\n`   | S6       |
//   | 120 lines (over 5 kB)   | a Resource   | the text, with `\n`   | S6       |
//   | answer to either        | n/a          | never kept in cache   | S6       |
//
// Guards on cost
//
//   - One link per node however many pages are opened (S2, S4), and one identify per link (S1, S4).
//   - A page served from the cache puts nothing on the wire (S2 counts the node's requests).
//   - Changing the setting costs one closed link and one new one, not more (S1).
//   - An unavailable identity makes no new one (S5).
//
// Not covered here
//
//   - A node the browser has to find a path to first (the path request is covered at reducer
//     level in `BrowserFeatureTests`).
//   - A link that drops between the identify and the request, or a lost identify packet.
//   - Other tabs showing the node when the setting changes: only the selected tab is reloaded.
//   - Whether the multi-line text field on screen produces these `.fieldChanged` values.
//   - That the long body really travelled as a Resource: the pod reports no progress for request
//     Resources, so S6 checks only that the packed request is over the one-packet limit.

/// One request as the node's page handler saw it.
struct Served: Equatable, Sendable {
    var path: String
    /// The hash of the identity the link was identified with, if it was.
    var identity: Data?
    var data: Data
}

/// The node's real endpoint, with a note taken of what its links reported.
struct RecordedNode: Reducer {
    let links: LockIsolated<[Data]>
    let identifications: LockIsolated<[Data]>

    var body: some ReducerOf<TransportEndpoint> {
        Reduce { _, action in
            switch action {
            case let .delegate(.linkEstablished(linkID, _)):
                links.withValue { $0.append(linkID) }
            case let .delegate(.linkIdentified(_, identity)):
                identifications.withValue { $0.append(identity.hash) }
            default:
                break
            }
            return .none
        }
        TransportEndpoint()
    }
}

/// A browser and a node, connected.
@MainActor
final class World {
    nonisolated static let start = Date(timeIntervalSince1970: 1_000_000)
    nonisolated static let index = "/page/index.mu"
    nonisolated static let about = "/page/about.mu"
    nonisolated static let author = "/page/author.mu"
    nonisolated static let save = "/page/save.mu"
    nonisolated static let members = "/page/members.mu"

    /// The node's `nomadnetwork.node` destination.
    let address: Data
    let keychain: InMemoryKeychain
    /// What the browser asked its endpoint for, in order.
    let sent = LockIsolated<[Sent]>([])
    /// What reached the node's page handler, in order.
    let served = LockIsolated<[Served]>([])
    let nodeLinks = LockIsolated<[Data]>([])
    let identifications = LockIsolated<[Data]>([])
    /// Identity hashes the node's author page recognises.
    let authors: LockIsolated<Set<Data>>
    /// The browser's wall clock.
    let now = LockIsolated(World.start)
    let browserClock = TestClock()
    let browser: StoreOf<BrowserFeature>
    let node: StoreOf<TransportEndpoint>
    private let wires: [AsyncStream<TCPEvent>.Continuation]

    init(keychain: InMemoryKeychain = InMemoryKeychain(), identifying: Bool = false,
         authors: Set<Data> = [], members: [Data] = []) async throws {
        let destination = try #require(Destination(kind: .single, direction: .in, appName: "nomadnetwork",
                                                   aspects: ["node"], identity: Identity()))
        let address = destination.hash
        let authors = LockIsolated(authors)
        let sent = sent, served = served, now = now, browserClock = browserClock
        let nodeLinks = nodeLinks, identifications = identifications

        // The socket: what one side writes, the other reads, in order.
        let toBrowser = AsyncStream<TCPEvent>.makeStream()
        let toNode = AsyncStream<TCPEvent>.makeStream()
        toBrowser.continuation.yield(.connected)
        toNode.continuation.yield(.connected)
        let browserSocket = TCPConnection(open: { _, _ in toBrowser.stream },
                                          send: { bytes in _ = toNode.continuation.yield(.data(bytes)) },
                                          close: { })
        let nodeSocket = TCPConnection(open: { _, _ in toNode.stream },
                                       send: { bytes in _ = toBrowser.continuation.yield(.data(bytes)) },
                                       close: { })

        // Everything the browser keeps between launches, written out so nothing is inherited.
        let entry = InterfaceEntry(name: "Blog host", host: "node", port: 4242)
        let state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [entry] }
        state.$discoveredNodes.withLock { $0 = [] }
        state.$identifyNodes.withLock { $0 = identifying ? [address] : [] }
        let blank = SavedSession.Tab(id: state.selectedTabID, addressText: "", url: nil, markup: nil,
                                     back: [], forward: [])
        state.$savedSession.withLock { $0 = SavedSession(tabs: [blank], selectedTabID: blank.id) }

        let browser = Store(initialState: state) { RecordedBrowser(log: sent) } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = browserClock
            $0.date = DateGenerator { now.value }
            $0.identityClient = .keychain(ops: keychain.ops)
            $0.tcpConnection = browserSocket
            $0.tcpConnectionPool = TCPConnectionPool { _ in browserSocket }
        }

        let responder = RequestResponder { path, data, identity in
            let visit = served.withValue { log -> Int in
                log.append(Served(path: path, identity: identity?.hash, data: data))
                return log.filter { $0.path == path }.count
            }
            let markup: String
            switch path {
            case World.index:
                markup = "#!c=300\n>Posts, edition \(visit)"
            case World.about:
                markup = ">About, edition \(visit)"
            case World.author:
                if let hash = identity?.hash, authors.value.contains(hash) {
                    markup = "#!c=0\n>Dashboard, edition \(visit)\n`<40x4|body`>\n`[Save`:/page/save.mu`*]"
                } else {
                    markup = "#!c=0\n>Not recognised, edition \(visit)"
                }
            case World.save:
                let body = World.field("field_body", in: data) ?? ""
                let lines = body.split(separator: "\n", omittingEmptySubsequences: false).count
                markup = "#!c=0\n>Saved \(lines) lines, \(body.utf8.count) bytes"
            case World.members:
                markup = "#!c=0\n>Members only, edition \(visit)"
            default:
                return nil
            }
            return MsgPack.encode(.bin(Data(markup.utf8)))
        }
        let node = Store(
            initialState: TransportEndpoint.State.tcp(TCPEndpoint.State(host: "browser", port: 4242,
                                                                        reconnectOnDrop: false))
        ) {
            RecordedNode(links: nodeLinks, identifications: identifications)
        } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.date = .constant(World.start)
            $0.tcpConnection = nodeSocket
            $0.tcpConnectionPool = TCPConnectionPool { _ in nodeSocket }
            $0.requestResponder = responder
        }

        self.address = address
        self.keychain = keychain
        self.authors = authors
        self.browser = browser
        self.node = node
        self.wires = [toBrowser.continuation, toNode.continuation]

        node.send(.registerLocalDestination(destination))
        for path in [World.index, World.about, World.author, World.save] {
            node.send(.registerRequestHandler(path: path, policy: .all))
        }
        node.send(.registerRequestHandler(path: World.members, policy: .list(members)))
        node.send(.start)
        browser.send(.task)
        try await eventually("both ends of the connection to come up") {
            browser.withState { $0.isConnected(entry) } && node.withState { $0.interfaces[InterfaceID("tcp")] != nil }
        }
        node.send(.announce(destinationHash: address, appData: Data("Blog".utf8)))
        try await eventually("the browser to hear the node's announce") {
            browser.withState { $0.nodeName(address) == "Blog" }
        }
    }

    func url(_ path: String) -> NomadURL { NomadURL(destinationHash: address, path: path) }

    /// Does what the person did, then waits for the selected tab to settle (a page or an error).
    func visit(_ action: BrowserFeature.Action) async throws {
        browser.send(action)
        try await eventually("the tab to settle after \(action)") { self.browser.withState { $0.current.load == nil } }
    }

    /// Opens a page of the node in the selected tab and returns the text now on screen.
    func open(_ path: String) async throws -> String {
        try await visit(.open(url(path)))
        return pageText
    }

    var pageText: String { browser.withState { $0.current.page?.document.plainText ?? "" } }
    var error: String? { browser.withState { $0.current.error } }

    func served(_ path: String) -> [Served] { served.value.filter { $0.path == path } }

    func close() {
        browser.send(.endpoint(.stop))
        node.send(.stop)
        for wire in wires { wire.finish() }
    }

    /// A string value out of a request's msgpack map.
    nonisolated static func field(_ name: String, in data: Data) -> String? {
        guard case let .map(pairs)? = MsgPack.decodeValue(data) else { return nil }
        for pair in pairs where pair.key == name {
            if case let .string(text) = pair.value { return text }
        }
        return nil
    }
}

@MainActor
@Suite(.serialized)
struct NodeScenarioTests {
    // MARK: - S1

    @Test func identifyIsOffUntilTurnedOnAndThenPrecedesTheFirstRequest() async throws {
        let world = try await World()
        let a = world.address

        // Off, the default: the node is asked anonymously, and no identity is made.
        #expect(try await world.open(World.author).contains("Not recognised"))
        #expect(world.served(World.author).map(\.identity) == [nil])
        #expect(world.served(World.author).first?.data == MsgPack.encode(.null))
        #expect(world.keychain.addCount == 0)
        #expect(world.browser.withState { $0.identity } == .absent)

        // Turned on for this node: the identity is made, and the page is asked for again over a
        // fresh link on which the identify goes first.
        try await world.visit(.setIdentify(node: a, on: true))
        let me = try #require(world.browser.withState { $0.identity.identity })
        #expect(world.keychain.addCount == 1)
        #expect(world.browser.withState { $0.identifiesToCurrentNode })
        #expect(world.served(World.author).map(\.identity) == [nil, me.hash])
        #expect(world.pageText.contains("Not recognised, edition 2"))
        let log = world.sent.value
        guard log.count == 6, case let .request(first, _, _) = log[1], case let .request(second, _, _) = log[5] else {
            Issue.record("unexpected traffic from the browser: \(log)")
            return
        }
        #expect(first != second)
        #expect(log == [
            .openLink(a),
            .request(link: first, path: World.author, data: Data()),
            .closeLink(first),
            .openLink(a),
            .identify(link: second, identity: me.hash),
            .request(link: second, path: World.author, data: Data()),
        ])
        #expect(world.nodeLinks.value.count == 2)
        #expect(world.identifications.value == [me.hash])

        // The blog owner adds the hash to the authors list: the dashboard, on the same link.
        world.authors.withValue { _ = $0.insert(me.hash) }
        try await world.visit(.reloadTapped)
        #expect(world.pageText.contains("Dashboard"))
        #expect(world.served(World.author).map(\.identity) == [nil, me.hash, me.hash])
        #expect(world.sent.value.dropFirst(6) == [.request(link: second, path: World.author, data: Data())])
        #expect(world.nodeLinks.value.count == 2)
        #expect(world.identifications.value == [me.hash])

        // Turned off again: a link can't be un-identified, so a fresh one, and no identity on it.
        try await world.visit(.setIdentify(node: a, on: false))
        #expect(world.pageText.contains("Not recognised"))
        #expect(world.served(World.author).map(\.identity) == [nil, me.hash, me.hash, nil])
        #expect(world.nodeLinks.value.count == 3)
        #expect(world.identifications.value == [me.hash])
        #expect(world.sent.value.filter(\.isIdentify).count == 1)
        #expect(world.keychain.addCount == 1)
        world.close()
    }

    // MARK: - S2

    @Test func aPageIsFetchedAgainOnlyAfterTheTimeItsHeaderGives() async throws {
        let world = try await World()
        func advance(to seconds: TimeInterval) { world.now.setValue(World.start.addingTimeInterval(seconds)) }
        let twelveHours: TimeInterval = 12 * 60 * 60

        // First visits. The header line itself is never shown.
        #expect(try await world.open(World.index).contains("Posts, edition 1"))
        #expect(!world.pageText.contains("#!c"))
        #expect(try await world.open(World.about).contains("About, edition 1"))

        // The list said 300 seconds.
        advance(to: 299)
        #expect(try await world.open(World.index).contains("Posts, edition 1"))
        advance(to: 300)
        #expect(try await world.open(World.about).contains("About, edition 1"))
        #expect(try await world.open(World.index).contains("Posts, edition 1"))
        #expect(world.served(World.index).count == 1)
        advance(to: 301)
        #expect(try await world.open(World.about).contains("About, edition 1"))
        #expect(try await world.open(World.index).contains("Posts, edition 2"))
        #expect(world.served(World.index).count == 2)

        // The about page said nothing: twelve hours.
        advance(to: twelveHours)
        #expect(try await world.open(World.about).contains("About, edition 1"))
        #expect(world.served(World.about).count == 1)
        advance(to: twelveHours + 1)
        #expect(try await world.open(World.about).contains("About, edition 2"))
        #expect(world.served(World.about).count == 2)

        // Reload fetches however fresh the copy is.
        try await world.visit(.reloadTapped)
        #expect(world.pageText.contains("About, edition 3"))
        #expect(world.served(World.about).count == 3)

        // Cost: every other visit above was answered from the copy, over one link, anonymously.
        #expect(world.served.value.count == 5)
        #expect(world.sent.value.filter(\.isRequest).count == 5)
        #expect(world.sent.value.filter { $0 == .openLink(world.address) }.count == 1)
        #expect(world.nodeLinks.value.count == 1)
        #expect(world.identifications.value == [])
        world.close()
    }

    // MARK: - S2b

    @Test func aPageMarkedDoNotCacheIsFetchedOnEveryVisit() async throws {
        let world = try await World()
        #expect(try await world.open(World.author).contains("Not recognised, edition 1"))
        #expect(try await world.open(World.index).contains("Posts, edition 1"))
        #expect(try await world.open(World.author).contains("Not recognised, edition 2"))
        // The list, visited in between, was kept.
        #expect(try await world.open(World.index).contains("Posts, edition 1"))
        #expect(world.served.value.map(\.path) == [World.author, World.index, World.author])
        world.close()
    }

    // MARK: - S3

    @Test(arguments: [true, false])
    func aPageTheNodeKeepsForItsMembersNeedsIdentify(identifying: Bool) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        let world = try await World(keychain: keychain, identifying: identifying, members: [me.hash])

        if identifying {
            #expect(try await world.open(World.members).contains("Members only"))
            #expect(world.served(World.members).map(\.identity) == [me.hash])
            #expect(world.identifications.value == [me.hash])
        } else {
            // The node drops the request without a word. The person is told, once the wait is up.
            world.browser.send(.open(world.url(World.members)))
            try await eventually("the request to go out") { world.sent.value.contains(where: \.isRequest) }
            try await Task.sleep(for: .milliseconds(50))
            for _ in 0..<3 where world.browser.withState({ $0.current.load != nil }) {
                await world.browserClock.advance(by: .seconds(15))
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(world.browser.withState { $0.current.load == nil })
            #expect(world.error == "The node didn't answer the page request.")
            #expect(world.browser.withState { $0.current.page == nil })
            // The link is still good, and the page behind the list was never run: the list's
            // request went first on the same link, so by now the node has dealt with it.
            #expect(try await world.open(World.index).contains("Posts, edition 1"))
            #expect(world.served(World.members).isEmpty)
            #expect(world.identifications.value == [])
            #expect(world.sent.value.filter(\.isIdentify).isEmpty)
            #expect(world.sent.value.filter { $0 == .openLink(world.address) }.count == 1)
        }
        #expect(keychain.addCount == 1)
        world.close()
    }

    // MARK: - S4

    @Test func twoTabsOpenedTogetherShareOneLinkAndOneIdentify() async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        let world = try await World(keychain: keychain, identifying: true, authors: [me.hash])
        let a = world.address

        world.browser.send(.open(world.url(World.author)))
        world.browser.send(.openInNewTab(world.url(World.index)))
        try await eventually("both tabs to settle") {
            world.browser.withState { $0.tabs.allSatisfy { $0.load == nil } }
        }

        let texts = world.browser.withState { $0.tabs.map { $0.page?.document.plainText ?? "" } }
        #expect(texts.count == 2)
        #expect(texts.first?.contains("Dashboard") == true)
        #expect(texts.last?.contains("Posts, edition 1") == true)
        #expect(world.served.value.map(\.path) == [World.author, World.index])
        #expect(world.served.value.map(\.identity) == [me.hash, me.hash])
        let log = world.sent.value
        guard log.count == 4, case let .identify(link, _) = log[1] else {
            Issue.record("unexpected traffic from the browser: \(log)")
            return
        }
        #expect(log == [
            .openLink(a),
            .identify(link: link, identity: me.hash),
            .request(link: link, path: World.author, data: Data()),
            .request(link: link, path: World.index, data: Data()),
        ])
        #expect(world.nodeLinks.value.count == 1)
        #expect(world.identifications.value == [me.hash])
        world.close()
    }

    // MARK: - S5

    @Test func anIdentityThatCannotBeReadSendsNothingAndWorksOnceItCan() async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        keychain.failRead(at: IdentityClient.location, status: keychainLocked)
        let world = try await World(keychain: keychain, identifying: true, authors: [me.hash])
        let a = world.address

        try await world.visit(.open(world.url(World.author)))
        let error = world.error ?? ""
        #expect(error.contains("nothing was requested"))
        #expect(error.contains("The keychain could not be read"))
        #expect(world.browser.withState { $0.current.page == nil })
        let log = world.sent.value
        guard log.count == 2, case let .closeLink(dropped) = log[1] else {
            Issue.record("unexpected traffic from the browser: \(log)")
            return
        }
        #expect(log == [.openLink(a), .closeLink(dropped)])
        // No new identity was made to get past it, and the setting is still on.
        #expect(keychain.addCount == 1)
        #expect(world.browser.withState { $0.identifyNodes } == [a])

        // The device is unlocked. Asking again works, without restarting the app.
        keychain.clearFailures()
        #expect(try await world.open(World.author).contains("Dashboard"))
        #expect(world.error == nil)
        // Only now does anything reach the node's pages, and it comes with the identity.
        #expect(world.served.value.map(\.path) == [World.author])
        #expect(world.served.value.map(\.identity) == [me.hash])
        #expect(world.identifications.value == [me.hash])
        #expect(world.sent.value.dropFirst(2).map(\.isIdentify) == [false, true, false])
        #expect(keychain.addCount == 1)
        world.close()
    }

    // MARK: - S6

    nonisolated static let shortBody = "First line\nSecond line"
    nonisolated static let longBody = (1...120)
        .map { "Line \($0) of a post that is longer than the field it was typed into." }
        .joined(separator: "\n")

    @Test(arguments: [shortBody, longBody])
    func aMultiLineFieldIsSubmittedWholeAndItsAnswerIsNotKept(body: String) async throws {
        let (keychain, me) = try keychainWithAnIdentity()
        let world = try await World(keychain: keychain, identifying: true, authors: [me.hash])
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).count
        // A request over 431 bytes packed (the pod's `LinkSession.requestMDU`) cannot go as one link
        // packet and is sent as a Resource. The pod does not report progress for request
        // Resources, so the size is the only sign of which way a body went.
        let ridesAResource = FormState.encode(["field_body": body]).count > 431
        #expect(ridesAResource == (body == Self.longBody))

        #expect(try await world.open(World.author).contains("Dashboard"))
        let document = try #require(world.browser.withState { $0.current.page?.document })
        let fields = document.lines.flatMap(\.elements).compactMap { element -> MicronField? in
            if case let .field(field) = element { return field }
            return nil
        }
        #expect(fields.map(\.name) == ["body"])
        #expect(fields.map(\.rows) == [4])
        let save = try #require(document.links.first { $0.target == ":/page/save.mu" })

        world.browser.send(.fieldChanged(name: "body", text: body))
        try await world.visit(.linkTapped(save))

        #expect(world.error == nil)
        #expect(world.pageText.contains("Saved \(lines) lines, \(body.utf8.count) bytes"))
        let received = world.served(World.save)
        #expect(received.count == 1)
        #expect(received.first.flatMap { World.field("field_body", in: $0.data) } == body)
        #expect(received.first?.identity == me.hash)
        // The answer to a form is shown, not kept: nothing is cached under the form's address.
        #expect(world.browser.withState { $0.cache[world.url(World.save)] } == nil)
        // Cost: the form went once, over the link already open.
        #expect(world.sent.value.filter(\.isRequest).count == 2)
        #expect(world.nodeLinks.value.count == 1)
        world.close()
    }
}
