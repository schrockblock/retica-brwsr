import Dependencies

/// Whether the browser stamps what it sends: its path requests and every link request.
///
/// RNS 1.6.2 nodes enforce network stamps and cannot be told not to: they drop an unstamped path
/// request or link request without a word, so a page behind one would never load. So the browser
/// stamps both, as 1.6.2 does by default. What we receive is not enforced (`enforceStamps` stays off),
/// so unstamped peers on older versions are still heard.
///
/// Announces are left unstamped (`stampDestinations` stays off) because the browser registers no
/// destination of its own and so never announces or answers a path request. Should it ever register
/// one, it must turn `stampDestinations` on and keep the mined stamp across launches, as ReTiCAMsgr's
/// `DestinationStampStore` does, or each launch would hold that destination's announces for a search.
///
/// Applied at `.task`, before the first interface is dialled. A dependency so that a test which is not
/// about stamping gets none (its test value is off) and needs no stamp generator; the tests about it
/// turn it on.
public struct NetworkStampPolicy: Sendable, Equatable {
    public var stampsWhatWeSend: Bool

    public init(stampsWhatWeSend: Bool) {
        self.stampsWhatWeSend = stampsWhatWeSend
    }

    public static let on = NetworkStampPolicy(stampsWhatWeSend: true)
    public static let off = NetworkStampPolicy(stampsWhatWeSend: false)
}

extension NetworkStampPolicy: DependencyKey {
    public static let liveValue = NetworkStampPolicy.on
    public static let testValue = NetworkStampPolicy.off
    public static let previewValue = NetworkStampPolicy.off
}

extension DependencyValues {
    public var networkStampPolicy: NetworkStampPolicy {
        get { self[NetworkStampPolicy.self] }
        set { self[NetworkStampPolicy.self] = newValue }
    }
}
