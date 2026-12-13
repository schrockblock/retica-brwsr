import Foundation
import ComposableArchitecture
import ReTiCATransport

public struct Bookmark: Equatable, Identifiable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var url: NomadURL
    /// nil = the top level. Optional so bookmarks saved before folders existed still decode.
    public var folderID: UUID?

    public init(id: UUID = UUID(), title: String, url: NomadURL, folderID: UUID? = nil) {
        self.id = id; self.title = title; self.url = url; self.folderID = folderID
    }
}

/// Pages the app ships knowing about.
public enum DefaultPages {
    /// STRUDEL, a NomadNet search engine: the first page a new install opens, and its first bookmark.
    public static let strudel = NomadURL(destinationHash: Data(hex: "64dacd09d0de0a11296763cfb404627f")!)

    public static let bookmarks: [Bookmark] = [
        Bookmark(id: UUID(uuidString: "5791DE10-0000-4000-8000-000000000001")!,
                 title: "🍎 STRUDEL - Search Engine", url: strudel),
    ]
}

public struct BookmarkFolder: Equatable, Identifiable, Codable, Sendable {
    public var id: UUID
    public var name: String
    /// nil = the top level.
    public var parentID: UUID?

    public init(id: UUID, name: String, parentID: UUID? = nil) {
        self.id = id; self.name = name; self.parentID = parentID
    }
}

/// What survives a relaunch of the open tabs: history, address and the page itself, so a
/// restored tab shows its page without going back to the network.
public struct SavedSession: Equatable, Codable, Sendable {
    public struct Tab: Equatable, Codable, Sendable {
        public var id: UUID
        public var addressText: String
        public var url: NomadURL?
        public var markup: String?
        public var back: [NomadURL]
        public var forward: [NomadURL]
    }

    public var tabs: [Tab]
    public var selectedTabID: UUID?

    public init(tabs: [Tab] = [], selectedTabID: UUID? = nil) {
        self.tabs = tabs; self.selectedTabID = selectedTabID
    }
}

/// A node heard announcing `nomadnetwork.node`.
public struct DiscoveredNode: Equatable, Identifiable, Codable, Sendable {
    public var destinationHash: Data
    public var name: String
    public var hops: Int
    public var lastHeard: Date
    public var id: Data { destinationHash }

    public init(destinationHash: Data, name: String, hops: Int, lastHeard: Date) {
        self.destinationHash = destinationHash; self.name = name; self.hops = hops; self.lastHeard = lastHeard
    }
}

/// A TCP Reticulum node to connect to (an rnsd `TCPServerInterface`).
public struct InterfaceEntry: Equatable, Identifiable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, host: String, port: Int, enabled: Bool = true) {
        self.id = id; self.name = name; self.host = host; self.port = port; self.enabled = enabled
    }

    public var interfaceID: InterfaceID { InterfaceID("tcp:\(host):\(port)") }

    public static let defaults: [InterfaceEntry] = [
        InterfaceEntry(id: UUID(uuidString: "6E0DE000-0000-4000-8000-000000000001")!,
                       name: "Gaefu", host: "gaefu.ddns.net", port: 4242),
    ]
}

extension SharedKey where Self == FileStorageKey<[Bookmark]>.Default {
    public static var bookmarks: Self {
        // The default only applies when there's no bookmarks file yet, i.e. a fresh install.
        Self[.fileStorage(.documentsDirectory.appending(component: "bookmarks.json")), default: DefaultPages.bookmarks]
    }
}

extension SharedKey where Self == FileStorageKey<[BookmarkFolder]>.Default {
    public static var bookmarkFolders: Self {
        Self[.fileStorage(.documentsDirectory.appending(component: "bookmark-folders.json")), default: []]
    }
}

extension SharedKey where Self == FileStorageKey<SavedSession>.Default {
    public static var savedSession: Self {
        Self[.fileStorage(.documentsDirectory.appending(component: "session.json")), default: SavedSession()]
    }
}

extension SharedKey where Self == FileStorageKey<[DiscoveredNode]>.Default {
    public static var discoveredNodes: Self {
        Self[.fileStorage(.documentsDirectory.appending(component: "discovered-nodes.json")), default: []]
    }
}

extension SharedKey where Self == FileStorageKey<[InterfaceEntry]>.Default {
    public static var interfaces: Self {
        Self[.fileStorage(.documentsDirectory.appending(component: "interfaces.json")), default: InterfaceEntry.defaults]
    }
}

extension SharedKey where Self == FileStorageKey<Set<Data>>.Default {
    /// Destination hashes of the nodes the user chose to identify to. Empty by default: the
    /// browser identifies to no node it wasn't told to.
    public static var identifyNodes: Self {
        Self[.fileStorage(.documentsDirectory.appending(component: "identify-nodes.json")), default: []]
    }
}

extension SharedKey where Self == AppStorageKey<Bool>.Default {
    public static var wrapLines: Self { Self[.appStorage("wrapLines"), default: true] }
}
