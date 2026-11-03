import ComposableArchitecture
import Foundation
import ReTiCAInterfaces
import ReTiCANode
import ReTiCATransport
import Testing
@testable import ReTiCaBrowserCore

@MainActor
struct FirstLaunchTests {
    let node = Data(hex: "00112233445566778899aabbccddeeff")!

    func makeStore(saved: SavedSession, configure: (inout BrowserFeature.State) -> Void = { _ in })
        -> TestStoreOf<BrowserFeature> {
        var state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [] }
        state.$savedSession.withLock { $0 = saved }
        configure(&state)
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
        }
        store.exhaustivity = .off
        return store
    }

    @Test func aFreshInstallOpensStrudel() async {
        let store = makeStore(saved: SavedSession())
        await store.send(.task)
        #expect(store.state.current.load?.url == DefaultPages.strudel)
        #expect(store.state.current.load?.phase == .findingPath)
        #expect(store.state.current.addressText == DefaultPages.strudel.string)
        await store.receive(\.endpoint.requestPath)
    }

    @Test func restoredTabsAreNotReplacedByStrudel() async {
        let saved = SavedSession(tabs: [.init(id: UUID(1), addressText: "", url: nil, markup: nil, back: [], forward: [])],
                                 selectedTabID: UUID(1))
        let store = makeStore(saved: saved)
        await store.send(.task)
        #expect(store.state.tabs.ids == [UUID(1)])
        #expect(store.state.current.load == nil)
    }

    @Test func aFreshInstallHasStrudelBookmarked() {
        let state = BrowserFeature.State()
        #expect(state.bookmarks.map(\.url) == [DefaultPages.strudel])
        #expect(state.bookmarks.first?.title == "🍎 STRUDEL - Search Engine")
    }

    @Test func strudelIsTheExampleAddress() {
        #expect(DefaultPages.strudel.string == "64dacd09d0de0a11296763cfb404627f:/page/index.mu")
    }

    @Test func anInterfaceComingUpRepeatsThePathSearch() async {
        let interface = InterfaceID("tcp:example:4242")
        let written = LockIsolated<[Data]>([])
        var state = BrowserFeature.State()
        state.$interfaces.withLock { $0 = [] }
        state.endpoint.tcpClients.append(TCPEndpoint.State(host: "example", port: 4242, interfaceID: interface))
        state.current.load = BrowserFeature.Load(id: UUID(50), url: NomadURL(destinationHash: node),
                                                 requestData: Data(), navigation: .push, phase: .findingPath)
        let store = TestStore(initialState: state) { BrowserFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.tcpConnection = TCPConnection(open: { _, _ in AsyncStream { $0.finish() } },
                                             send: { data in written.withValue { $0.append(data) } },
                                             close: {})
        }
        store.exhaustivity = .off
        await store.send(.endpoint(.tcpClients(.element(id: interface, action: .interface(.connectionEvent(.connected))))))
        await store.receive(\.endpoint.requestPath)
        await store.finish(timeout: .seconds(1))
        #expect(store.state.current.load?.phase == .findingPath)
        // The path request actually went out over the interface that just came up.
        #expect(!written.value.isEmpty)
    }

    @Test func anInterfaceComingUpLeavesOtherLoadsAlone() async {
        let interface = InterfaceID("tcp:example:4242")
        let store = makeStore(saved: SavedSession()) { state in
            state.endpoint.tcpClients.append(TCPEndpoint.State(host: "example", port: 4242, interfaceID: interface))
            state.current.load = BrowserFeature.Load(id: UUID(50), url: NomadURL(destinationHash: self.node),
                                                     requestData: Data(), navigation: .push, phase: .requesting,
                                                     linkID: Data(repeating: 1, count: 16))
        }
        await store.send(.endpoint(.tcpClients(.element(id: interface, action: .interface(.connectionEvent(.connected))))))
        #expect(store.state.current.load?.phase == .requesting)
    }
}
