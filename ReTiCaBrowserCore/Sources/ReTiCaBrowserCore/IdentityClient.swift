import ComposableArchitecture
import Foundation
import ReTiCA
import ReTiCAKeychain

/// The user's Reticulum identity: the per-device one shared with their other Reticulum apps
/// (ReticaMsgr, Nbhd, ReticaSocial) through a Keychain access group. Every Keychain rule lives
/// in ReTiCA's `IdentityKeychain`; this only names the location and maps outcomes.
///
/// The browser reads the identity at launch and creates one only when the user first asks to
/// identify to a node (or taps Create Identity). A Keychain error is never answered by minting.
public struct IdentityClient: Sendable {
    public enum Status: Equatable, Sendable {
        /// No identity on this device yet.
        case absent
        case loaded(Identity)
        /// The Keychain couldn't say. Retryable; nothing was created or changed.
        case unavailable(String)

        public var identity: Identity? {
            if case let .loaded(identity) = self { return identity }
            return nil
        }
    }

    /// Reads the identity. Never creates one.
    public var load: @Sendable () -> Status
    /// Reads the identity, creating it only when none exists anywhere.
    public var loadOrCreate: @Sendable () -> Status

    public init(load: @escaping @Sendable () -> Status, loadOrCreate: @escaping @Sendable () -> Status) {
        self.load = load
        self.loadOrCreate = loadOrCreate
    }
}

extension IdentityClient {
    /// The shared item every app on the team reads. There is no legacy location: the browser
    /// never had an identity of its own.
    public static let location = IdentityKeychain.Location(
        service: "reticulum.identity",
        accessGroup: "HK6WSAR793.co.lithobyte.reticulum.identity")

    public static func keychain(ops: KeychainOps) -> IdentityClient {
        IdentityClient(
            load: {
                switch IdentityKeychain.load(shared: location, ops: ops) {
                case let .loaded(identity), let .migrated(identity): .loaded(identity)
                case .absent: .absent
                case let .failed(failure): .unavailable(describe(failure))
                }
            },
            loadOrCreate: {
                switch IdentityKeychain.loadOrCreate(shared: location, ops: ops) {
                case let .loaded(identity), let .created(identity), let .migrated(identity): .loaded(identity)
                case let .failed(failure): .unavailable(describe(failure))
                }
            })
    }

    /// Public facts only (statuses and service names), never key material. Exhaustive with no
    /// `default:` so a new ReTiCA failure fails to compile until someone decides how to show it.
    static func describe(_ failure: IdentityKeychain.Failure) -> String {
        switch failure {
        case let .readFailed(location, status):
            "The keychain could not be read (\(location.service), status \(status)). If the device is locked, unlock it and try again."
        case let .corrupt(location):
            "The identity stored under \(location.service) is not a valid Reticulum key. It has been left untouched."
        case let .addFailed(status):
            "The identity could not be saved to the keychain (status \(status))."
        case let .verifyFailed(status):
            "The identity saved to the keychain could not be read back (status \(status.map(String.init) ?? "none"))."
        case .mintFailed:
            "A new identity could not be created."
        case let .invalidLocation(location):
            "The keychain location \(location.service) has no access group."
        case let .unexpectedItem(service):
            "An identity item exists under \(service) outside the shared location. Nothing was changed."
        case let .ambiguousItems(location, count):
            "There are \(count) identity items under \(location.service); the app will not pick one."
        case let .synchronizableItem(location):
            "The identity under \(location.service) is synced with iCloud; only a device-local identity is used."
        }
    }
}

extension IdentityClient: DependencyKey {
    public static let liveValue = IdentityClient.keychain(ops: .live)
    /// An empty in-memory keychain: tests and previews never touch the real one.
    public static var testValue: IdentityClient { .keychain(ops: InMemoryKeychain().ops) }
    public static var previewValue: IdentityClient { .keychain(ops: InMemoryKeychain().ops) }
}

extension DependencyValues {
    public var identityClient: IdentityClient {
        get { self[IdentityClient.self] }
        set { self[IdentityClient.self] = newValue }
    }
}
