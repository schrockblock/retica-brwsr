import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAInterfaces
import ReTiCANode
import ReTiCATransport
import Testing
@testable import ReTiCaBrowserCore

// RNS 1.6.2 nodes drop an unstamped path request or link request without a word. The browser stamps
// both, switched on at `.task` before the first interface is dialled. It announces nothing (it
// registers no destination), so it has no announce stamp to mine or keep.
//
//   policy   switches when the first dial and the first path request are made   path request on the wire
//   on       stampPathRequests and alwaysStampLinkRequests both on               64 bytes (stamped)
//   off      the test value, which every other test runs with: covered by them   none

@MainActor
struct NetworkStampTests {
    let interface = InterfaceID("tcp:example:4242")

    private struct Switches: Equatable {
        var pathRequests: Bool
        var linkRequests: Bool
    }

    @Test func theBrowserStampsItsPathAndLinkRequestsFromBeforeTheFirstDial() async throws {
        var state = BrowserFeature.State()
        state.$interfaces.withLock {
            $0 = [InterfaceEntry(id: UUID(7), name: "Example", host: "example", port: 4242)]
        }
        // A fresh install: `.task` opens STRUDEL, so it asks for a path.
        state.$savedSession.withLock { $0 = SavedSession() }
        let strudel = DefaultPages.strudel.destinationHash
        let atDial = LockIsolated<[Switches]>([])
        let atPathRequest = LockIsolated<[Switches]>([])
        let pathRequestPayloads = LockIsolated<[Data]>([])
        let store = TestStore(initialState: state) {
            CombineReducers {
                Reduce<BrowserFeature.State, BrowserFeature.Action> { state, action in
                    let now = Switches(pathRequests: state.endpoint.transport.stampPathRequests,
                                       linkRequests: state.endpoint.linkPlane.alwaysStampLinkRequests)
                    switch action {
                    case .endpoint(.tcpClients(.element(_, .connect))):
                        atDial.withValue { $0.append(now) }
                    case .endpoint(.requestPath):
                        atPathRequest.withValue { $0.append(now) }
                    case let .endpoint(.transport(.delegate(.transmit(_, raw)))):
                        if let packet = Packet(raw: raw), packet.payload.prefix(16) == strudel {
                            pathRequestPayloads.withValue { $0.append(packet.payload) }
                        }
                    default:
                        break
                    }
                    return .none
                }
                BrowserFeature()
            }
        } withDependencies: {
            $0.uuid = .incrementing
            $0.continuousClock = TestClock()
            $0.networkStampPolicy = .on
            $0.pathRequestStampGenerator = .liveValue
            $0.tcpConnection = TCPConnection(open: { _, _ in AsyncStream { _ in } }, send: { _ in }, close: {})
        }
        store.exhaustivity = .off

        await store.send(.task)
        #expect(store.state.endpoint.transport.stampPathRequests, "the browser stamps its path requests")
        #expect(store.state.endpoint.linkPlane.alwaysStampLinkRequests, "and every link request")
        try await eventually("the first dial") { !atDial.value.isEmpty }
        try await eventually("the first path request") { !atPathRequest.value.isEmpty }
        let on = Switches(pathRequests: true, linkRequests: true)
        #expect(atDial.value.first == on, "on before the first interface is dialled")
        #expect(atPathRequest.value.first == on, "and before the first path request")

        // The interface comes up, and the path search is repeated over it: the request on the wire
        // carries its stamp (48 bytes of destination, sender and tag, then the 16-byte stamp).
        await store.send(.endpoint(.tcpClients(.element(id: interface, action: .interface(.connectionEvent(.connected))))))
        try await eventually("the path request on the wire", within: .seconds(30)) { !pathRequestPayloads.value.isEmpty }
        #expect(pathRequestPayloads.value.allSatisfy { $0.count == 64 }, "every path request sent is stamped")
        await store.send(.endpoint(.removeTCPClient(interface)))
        await store.skipReceivedActions(strict: false)
    }
}
