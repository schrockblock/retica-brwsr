import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAKeychain
import ReTiCANode
import Testing
@testable import ReTiCaBrowserCore

/// What the browser asked its Reticulum endpoint to do, in the order it asked.
enum Sent: Equatable, Sendable {
    case requestPath(Data)
    case openLink(Data)
    case identify(link: Data, identity: Data)
    case request(link: Data, path: String, data: Data)
    case closeLink(Data)

    var isRequest: Bool {
        if case .request = self { return true }
        return false
    }

    var isIdentify: Bool {
        if case .identify = self { return true }
        return false
    }
}

/// The real `BrowserFeature`, with a note taken of each thing it asks the endpoint for. The
/// note is taken when the action is reduced, which is also the order frames reach the wire.
struct RecordedBrowser: Reducer {
    let log: LockIsolated<[Sent]>

    var body: some ReducerOf<BrowserFeature> {
        Reduce { _, action in
            switch action {
            case let .endpoint(.requestPath(destinationHash)):
                log.withValue { $0.append(.requestPath(destinationHash)) }
            case let .endpoint(.openLink(destinationHash)):
                log.withValue { $0.append(.openLink(destinationHash)) }
            case let .endpoint(.identifyOverLink(linkID, identity)):
                log.withValue { $0.append(.identify(link: linkID, identity: identity.hash)) }
            case let .endpoint(.sendRequestOverLink(linkID, path, data, _)):
                log.withValue { $0.append(.request(link: linkID, path: path, data: data)) }
            case let .endpoint(.closeLink(linkID)):
                log.withValue { $0.append(.closeLink(linkID)) }
            default:
                break
            }
            return .none
        }
        BrowserFeature()
    }
}

/// A Keychain that already holds the device's shared identity, as when another Reticulum app
/// made it (or this one did on an earlier launch). Its `addCount` starts at 1.
func keychainWithAnIdentity() throws -> (InMemoryKeychain, Identity) {
    let keychain = InMemoryKeychain()
    let identity = try #require(IdentityClient.keychain(ops: keychain.ops).loadOrCreate().identity)
    return (keychain, identity)
}

/// errSecInteractionNotAllowed: what the Keychain answers while the device is locked.
let keychainLocked: Int32 = -25308

struct TimedOut: Error, CustomStringConvertible {
    var description: String
}

/// Waits, in real time, for something the two stores do between themselves. Bounded: a
/// scenario that never gets there fails here rather than hanging.
@MainActor
func eventually(_ what: String, within timeout: Duration = .seconds(10),
                _ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { throw TimedOut(description: "Timed out waiting for \(what)") }
        try await Task.sleep(for: .milliseconds(2))
    }
}
