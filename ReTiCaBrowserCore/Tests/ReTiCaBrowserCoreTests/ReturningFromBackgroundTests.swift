import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAInterfaces
import ReTiCANode
import ReTiCATransport
import Testing
@testable import ReTiCaBrowserCore

// The promise: a Reticulum link I tap in another app opens its page, even though the browser sat
// in the background meanwhile, and the browser keeps loading pages afterwards.
//
// Found on a device (2026-12-22): iOS closes the browser's socket to its node while it is in the
// background without telling it. A link brings the browser back and starts a load at once, before
// the drop is reported, so the load's first packet goes into the dead socket. Two things then
// went wrong:
//   1. A load opening a link was not restarted when the socket came back, so it waited out the
//      link's establishment deadline.
//   2. After that deadline the browser forgets the path and asks for it again. The hub answers
//      with the announce the transport has already seen, which it reports as `.pathConfirmed`,
//      not `.pathLearned`. The browser ignored `.pathConfirmed`, so the tab sat on "looking for a
//      path" until it timed out, for every node it had already heard.
//
// What these tests run: the real `BrowserFeature`, `TransportEndpoint`, `Transport` and
// `LinkPlane`, with real announce bytes from a node identity. Faked: the socket (`FakeHub`, which
// can die silently and come back), the clock, the UUIDs.
//
// What they do not model:
//   - The node answering a link request. A load is followed as far as its LINKREQUEST going out
//     on a live socket; no page is fetched.
//   - iOS deciding when to kill the socket, and the order it reports the drop and the return.
//     The order here is the one recorded on the device: link, then drop, then `becameActive`.
//   - `TCPEndpoint`'s own reconnect on drop (off here): the device recovered through
//     `becameActive`'s redial, which is what runs here.
//
// Scenario matrix. Dimension: what the tab's load was doing when its packets met the dead socket.
// "live" = the socket after the reconnect.
//
//   Load when the link arrives        | Socket alive                  | Socket died silently
//   ----------------------------------+-------------------------------+-------------------------------------
//   finding a path (node unheard)     | none: covered by FirstLaunch- | path request repeated on live, once
//                                     | Tests' interface-up tests     |
//   opening a link (path known)       | one LINKREQUEST, no repeat on | LINKREQUEST repeated on live at once,
//                                     | an unrelated reconnect        | one per node however many tabs wait
//   link timed out, path re-asked:    |                               |
//     hub replays a seen announce     | tab opens a link (same code   | tab opens a link
//                                     | path: the reply is identical) |
//     node announces afresh           | none: `.pathLearned`, covered | none: same
//                                     | by BrowserFeatureTests        |
//   requesting over an open link      | n/a: no dead socket           | n/a here: the link closes and the tab
//                                     |                               | shows an error (not stuck); not this fix
//
// Guards on cost: a replayed announce no tab waits for opens nothing and leaves the discovered
// node as it was; a reconnect opens no link for a tab whose path is on another interface.

/// One fake TCP hub per host. Each dial gets the next connection; what the browser sends is
/// recorded per connection, deframed into packets.
final class FakeHub: Sendable {
    struct Sent: Sendable {
        let host: String
        let connection: Int
        let isLinkRequest: Bool
        let isData: Bool
        let destinationHash: Data
        let payload: Data
    }

    private let streams: [String: [(AsyncStream<TCPEvent>, AsyncStream<TCPEvent>.Continuation)]]
    private let dials = LockIsolated<[String: Int]>([:])
    let sent = LockIsolated<[Sent]>([])

    init(hosts: [String], connectionsPerHost: Int = 4) {
        var streams: [String: [(AsyncStream<TCPEvent>, AsyncStream<TCPEvent>.Continuation)]] = [:]
        for host in hosts {
            streams[host] = (0..<connectionsPerHost).map { _ in AsyncStream<TCPEvent>.makeStream() }
        }
        self.streams = streams
    }

    var connection: TCPConnection {
        TCPConnection(
            open: { host, _ in
                let index = self.dials.withValue { dials -> Int in
                    defer { dials[host, default: 0] += 1 }
                    return dials[host, default: 0]
                }
                return self.streams[host]![index].0
            },
            // Each interface sends only while it is connected, so the latest dial is the sender.
            // With two hosts the sender is unknown here; the tests with two hosts only count
            // LINKREQUESTs, which name their destination.
            send: { data in
                var deframer = HDLCDeframer()
                for frame in deframer.ingest(data) {
                    guard let packet = Packet(raw: frame) else { continue }
                    let dials = self.dials.value
                    let host = dials.count == 1 ? dials.keys.first! : "?"
                    let sent = Sent(host: host, connection: (dials[host] ?? 1) - 1,
                                    isLinkRequest: packet.packetType == .linkRequest,
                                    isData: packet.packetType == .data,
                                    destinationHash: packet.destinationHash, payload: packet.payload)
                    self.sent.withValue { $0.append(sent) }
                }
            },
            close: {})
    }

    func yield(_ event: TCPEvent, host: String, connection: Int) {
        streams[host]![connection].1.yield(event)
    }

    func linkRequests(to destination: Data, connection: Int? = nil) -> Int {
        sent.value.filter {
            $0.isLinkRequest && $0.destinationHash == destination
                && (connection == nil || $0.connection == connection)
        }.count
    }

    func pathRequests(for destination: Data, connection: Int) -> Int {
        sent.value.filter {
            $0.isData && $0.payload.prefix(16) == destination && $0.connection == connection
        }.count
    }
}

/// A NomadNet node: its identity, destination, and the bytes of one announce of it.
struct FakeNode {
    let identity = Identity()
    var destination: Data {
        Destination.hash(identityHash: identity.hash, appName: BrowserFeature.appName, aspects: BrowserFeature.aspects)
    }
    var url: NomadURL { NomadURL(destinationHash: destination, path: "/page/index.mu") }
    var link: URL { URL(string: "nomadnetwork://\(destination.hex):/page/index.mu")! }

    /// One announce, emitted at `emitted`. Sending the same one twice is a replay; `pathResponse`
    /// marks it as a hub's answer to a path request.
    func announce(emitted: UInt64 = 1000, pathResponse: Bool = false) -> Data {
        let nameHash = Destination.nameHash(appName: BrowserFeature.appName, aspects: BrowserFeature.aspects)
        let random = Announce.randomHash(now: emitted, randomPrefix: Data(repeating: 0xA5, count: 5))
        let payload = Announce.buildPayload(identity: identity, destinationHash: destination, nameHash: nameHash,
                                            randomHash: random, appData: Data("Test node".utf8))
        let packet = Packet(packetType: .announce, destinationType: .single,
                            context: pathResponse ? .pathResponse : .none, hops: 2,
                            destinationHash: destination, payload: payload)
        return HDLC.frame(try! packet.packed())
    }
}

@MainActor
struct ReturningFromBackgroundTests {
    let host = "hub"
    var interface: InterfaceID { InterfaceID("tcp:\(host):4242") }
    /// The wall clock the browser reads (last heard, cache expiry).
    let now = LockIsolated(Date(timeIntervalSince1970: 1_000))

    func makeStore(hub: FakeHub, hosts: [String] = ["hub"]) -> (TestStoreOf<BrowserFeature>, TestClock<Duration>) {
        let clock = TestClock()
        var state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [] }
        state.$savedSession.withLock { $0 = SavedSession() }
        state.$discoveredNodes.withLock { $0 = [] }
        state.hasRestoredSession = true
        for host in hosts {
            state.endpoint.tcpClients.append(TCPEndpoint.State(host: host, port: 4242, reconnectOnDrop: false,
                                                               interfaceID: InterfaceID("tcp:\(host):4242")))
        }
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = clock
            $0.date = DateGenerator { [now] in now.value }
            $0.tcpConnection = hub.connection
        }
        store.exhaustivity = .off
        return (store, clock)
    }

    /// Lets effects run until `condition` holds, or fails the test. A non-exhaustive `TestStore`
    /// shows what its effects did only once their actions are skipped, so each check skips them.
    func eventually(_ store: TestStoreOf<BrowserFeature>, _ comment: Comment,
                    sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
        // Generous, for a loaded machine; it returns as soon as the condition holds.
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            await store.skipReceivedActions(strict: false)
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        await store.skipReceivedActions(strict: false)
        #expect(condition(), comment, sourceLocation: sourceLocation)
    }

    /// Lets every pending effect run, for asserting that something did NOT happen.
    func settle(_ store: TestStoreOf<BrowserFeature>) async {
        try? await Task.sleep(for: .milliseconds(500))
        await store.skipReceivedActions(strict: false)
    }

    /// Dials the hub and hears `node` announce over it.
    func connectAndHear(_ node: FakeNode, store: TestStoreOf<BrowserFeature>, hub: FakeHub,
                        host: String? = nil) async {
        let host = host ?? self.host
        let interface = InterfaceID("tcp:\(host):4242")
        await store.send(.endpoint(.tcpClients(.element(id: interface, action: .connect))))
        hub.yield(.connected, host: host, connection: 0)
        await eventually(store, "the hub is connected") { store.state.endpoint.interfaces[interface] != nil }
        hub.yield(.data(node.announce()), host: host, connection: 0)
        await eventually(store, "the node's path is learned") { store.state.endpoint.learned[node.destination] != nil }
    }

    /// The socket died while the browser was away; iOS reports it now, and the browser, active
    /// again, redials. Connection 1 is the live one after this.
    func socketDropReportedThenRedial(store: TestStoreOf<BrowserFeature>, hub: FakeHub) async {
        hub.yield(.disconnected(reason: "killed in the background"), host: host, connection: 0)
        await eventually(store, "the drop is seen") { store.state.endpoint.interfaces[interface] == nil }
        await store.send(.becameActive)
        hub.yield(.connected, host: host, connection: 1)
        await eventually(store, "the hub is back") { store.state.endpoint.interfaces[interface] != nil }
    }

    /// Moves the clock just past a link request's establishment deadline, in one step, and waits
    /// for the browser to give up on the link and look for the path again. One step, so the path
    /// search that follows starts its own timeout after the clock has stopped.
    func passLinkDeadline(store: TestStoreOf<BrowserFeature>, clock: TestClock<Duration>,
                          sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = LinkTiming.initiatorEstablishmentTimeout(bitrate: InterfaceProfile.tcp.bitrate, wireHops: 2)
        #expect(deadline + 1 < Double(BrowserFeature.pathTimeout.components.seconds), sourceLocation: sourceLocation)
        await clock.advance(by: .seconds(deadline + 1))
        await eventually(store, "the link timed out and the path is asked for again", sourceLocation: sourceLocation) {
            store.state.current.load?.phase == .findingPath
        }
    }

    // MARK: Socket died silently

    @Test func aLinkToAKnownNodeIsReopenedAsSoonAsTheSocketComesBack() async {
        let hub = FakeHub(hosts: [host])
        let node = FakeNode()
        let (store, _) = makeStore(hub: hub)
        await connectAndHear(node, store: store, hub: hub)

        // The link arrives before the drop is reported: its LINKREQUEST goes into the dead socket.
        await store.send(.openURL(node.link))
        await eventually(store, "the LINKREQUEST went out before the drop") { hub.linkRequests(to: node.destination, connection: 0) == 1 }
        #expect(store.state.current.load?.phase == .connecting)

        await socketDropReportedThenRedial(store: store, hub: hub)

        // No clock advance: the load must not wait out the dead link's establishment deadline.
        await eventually(store, "a LINKREQUEST is sent on the live socket") {
            hub.linkRequests(to: node.destination, connection: 1) == 1
        }
        #expect(store.state.current.load?.phase == .connecting)
        #expect(store.state.current.error == nil)
    }

    @Test func twoTabsWaitingOnOneNodeReopenOneLink() async {
        let hub = FakeHub(hosts: [host])
        let node = FakeNode()
        let (store, _) = makeStore(hub: hub)
        await connectAndHear(node, store: store, hub: hub)

        await store.send(.openURL(node.link))
        await store.send(.openURL(node.link))
        await socketDropReportedThenRedial(store: store, hub: hub)

        await eventually(store, "a LINKREQUEST is sent on the live socket") {
            hub.linkRequests(to: node.destination, connection: 1) >= 1
        }
        await settle(store)
        #expect(hub.linkRequests(to: node.destination, connection: 1) == 1)
        #expect(store.state.tabs.filter { $0.load?.phase == .connecting }.count == 2)
    }

    @Test func aPathSearchForAnUnheardNodeIsRepeatedOnceOnTheLiveSocket() async {
        let hub = FakeHub(hosts: [host])
        let heard = FakeNode()
        let unheard = FakeNode()
        let (store, _) = makeStore(hub: hub)
        await connectAndHear(heard, store: store, hub: hub)

        await store.send(.openURL(unheard.link))
        #expect(store.state.current.load?.phase == .findingPath)
        await socketDropReportedThenRedial(store: store, hub: hub)

        await eventually(store, "the path request is repeated on the live socket") {
            hub.pathRequests(for: unheard.destination, connection: 1) == 1
        }
        await settle(store)
        #expect(hub.pathRequests(for: unheard.destination, connection: 1) == 1)
        #expect(store.state.current.load?.phase == .findingPath)
    }

    @Test func whenTheHubReplaysASeenAnnounceAfterALinkTimeoutTheTabOpensALink() async {
        let hub = FakeHub(hosts: [host])
        let node = FakeNode()
        let (store, clock) = makeStore(hub: hub)
        await connectAndHear(node, store: store, hub: hub)

        await store.send(.openURL(node.link))
        await socketDropReportedThenRedial(store: store, hub: hub)

        // Whatever link attempts were made, none is answered: the deadline passes, and the browser
        // forgets the path and asks for it again.
        await passLinkDeadline(store: store, clock: clock)
        await eventually(store, "the path is asked for on the live socket") {
            hub.pathRequests(for: node.destination, connection: 1) >= 1
        }
        let linkRequestsBefore = hub.linkRequests(to: node.destination, connection: 1)

        // The hub answers with the announce already heard, as a path response.
        hub.yield(.data(node.announce(pathResponse: true)), host: host, connection: 1)

        await eventually(store, "the tab opens a link over the confirmed path") {
            store.state.current.load?.phase == .connecting
        }
        await eventually(store, "a new LINKREQUEST goes out") {
            hub.linkRequests(to: node.destination, connection: 1) == linkRequestsBefore + 1
        }
        #expect(store.state.current.error == nil)
    }

    // MARK: Socket alive

    @Test func whenTheHubReplaysASeenAnnounceWithTheSocketAliveTheTabOpensALink() async {
        let hub = FakeHub(hosts: [host])
        let node = FakeNode()
        let (store, clock) = makeStore(hub: hub)
        await connectAndHear(node, store: store, hub: hub)

        await store.send(.openURL(node.link))
        await passLinkDeadline(store: store, clock: clock)
        let linkRequestsBefore = hub.linkRequests(to: node.destination, connection: 0)

        hub.yield(.data(node.announce(pathResponse: true)), host: host, connection: 0)

        await eventually(store, "the tab opens a link over the confirmed path") {
            store.state.current.load?.phase == .connecting
        }
        await eventually(store, "a new LINKREQUEST goes out") {
            hub.linkRequests(to: node.destination, connection: 0) == linkRequestsBefore + 1
        }
    }

    // MARK: Guards on cost

    @Test func aReplayedAnnounceNoTabWaitsForOpensNothing() async {
        let hub = FakeHub(hosts: [host])
        let node = FakeNode()
        let (store, _) = makeStore(hub: hub)
        await connectAndHear(node, store: store, hub: hub)
        let discovered = store.state.discoveredNodes
        #expect(discovered.map(\.destinationHash) == [node.destination])

        // An hour later the route is dropped and the hub replays the announce: the transport
        // reports `.pathConfirmed`, and no tab is waiting for it. A copy is not the node speaking,
        // so when it was last heard stays as it was.
        now.withValue { $0 = $0.addingTimeInterval(3600) }
        await store.send(.endpoint(.transport(.dropPath(destinationHash: node.destination))))
        hub.yield(.data(node.announce(pathResponse: true)), host: host, connection: 0)
        await eventually(store, "the route is back") { store.state.endpoint.learned[node.destination] != nil }
        await settle(store)

        #expect(hub.linkRequests(to: node.destination) == 0)
        #expect(store.state.tabs.allSatisfy { $0.load == nil })
        #expect(store.state.discoveredNodes == discovered)
    }

    @Test func aReconnectOpensNoLinkForATabWhosePathIsOnAnotherInterface() async {
        let hub = FakeHub(hosts: ["hub", "other"])
        let node = FakeNode()
        let (store, _) = makeStore(hub: hub, hosts: ["hub", "other"])
        await connectAndHear(node, store: store, hub: hub, host: "hub")

        await store.send(.openURL(node.link))
        await eventually(store, "the LINKREQUEST went out") { hub.linkRequests(to: node.destination) == 1 }

        // Another node connection comes up for the first time; the link to this node is fine.
        let other = InterfaceID("tcp:other:4242")
        await store.send(.endpoint(.tcpClients(.element(id: other, action: .connect))))
        hub.yield(.connected, host: "other", connection: 0)
        await eventually(store, "the other hub is connected") { store.state.endpoint.interfaces[other] != nil }
        await settle(store)

        #expect(hub.linkRequests(to: node.destination) == 1)
        #expect(store.state.current.load?.phase == .connecting)
    }
}
