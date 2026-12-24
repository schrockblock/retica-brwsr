import Foundation
import ComposableArchitecture
import ReTiCA
import ReTiCAInterfaces
import ReTiCATransport
import ReTiCANode

/// One open page and its history.
public struct BrowserTab: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var addressText = ""
    public var page: BrowserFeature.Page?
    public var load: BrowserFeature.Load?
    public var error: String?
    public var back: [NomadURL] = []
    public var forward: [NomadURL] = []
    public var form = FormState()

    public init(id: UUID) { self.id = id }
}

/// The whole app: a Reticulum endpoint plus a tabbed NomadNet page browser on top of it.
///
/// Loading a page mirrors NomadNet's `Browser`: find a path to the node if we have none, open a
/// link to its `nomadnetwork.node` destination, `request(path, data)` over the link, and render
/// the Micron markup that comes back. One link per node is kept open and shared by every tab.
///
/// ReTiCA doesn't hand back a request id when a request is sent, so a response can only be
/// matched to its link. A link therefore carries one request at a time (`busyLinks`); a tab
/// that wants a busy link waits in `.queued` and goes when the link frees up.
@Reducer
public struct BrowserFeature {
    public static let appName = "nomadnetwork"
    public static let aspects = ["node"]
    public static let pathTimeout: Duration = .seconds(30)

    public enum Tab: Hashable, Sendable {
        case browser, bookmarks, discover, interfaces
    }

    public struct Page: Equatable, Sendable {
        public var url: NomadURL
        public var markup: String
        public var document: MicronDocument
    }

    public struct Load: Equatable, Sendable {
        public enum Phase: Equatable, Sendable {
            case findingPath
            case connecting
            /// Waiting for another tab's request on the same link to finish.
            case queued
            case requesting
            case receiving(Double)
        }

        public enum Navigation: Equatable, Sendable {
            case push, back, forward, reload
        }

        public var id: UUID
        public var url: NomadURL
        public var requestData: Data
        public var navigation: Navigation
        public var phase: Phase
        public var linkID: Data?
        /// Set once a timed-out link establishment has been retried over a fresh path.
        public var retriedPath = false

        /// The request is on the wire and this load owns the link's response.
        public var isInFlight: Bool {
            switch phase {
            case .requesting, .receiving: true
            default: false
            }
        }
    }

    @ObservableState
    public struct State: Equatable {
        public var endpoint: TransportEndpoint.State
        @Shared(.bookmarks) public var bookmarks
        @Shared(.bookmarkFolders) public var bookmarkFolders
        @Shared(.savedSession) public var savedSession
        @Shared(.discoveredNodes) public var discoveredNodes
        @Shared(.interfaces) public var interfaces
        @Shared(.wrapLines) public var wrapLines
        /// Nodes to identify to when a link to them is established. Off (absent) by default.
        @Shared(.identifyNodes) public var identifyNodes

        /// The user's identity as last read from the Keychain. Read at launch, created on first use.
        public var identity: IdentityClient.Status = .absent
        public var tab: Tab = .browser
        /// Never empty.
        public var tabs: IdentifiedArrayOf<BrowserTab>
        public var selectedTabID: UUID
        public var isShowingTabs = false
        /// Node destination hash → the link we opened to it.
        public var activeLinks: [Data: Data] = [:]
        /// Links with a request outstanding, whether or not a tab still waits for it.
        public var busyLinks: Set<Data> = []
        /// Pages fetched without request data, each kept for as long as its `#!c=` header allows
        /// (12 hours without one), so back/forward and repeat visits don't refetch.
        public var cache: [NomadURL: CachedPage] = [:]
        /// The saved tabs have been read back; until then nothing is saved over them.
        public var hasRestoredSession = false

        public init(endpoint: TransportEndpoint.State = TransportEndpoint.State()) {
            self.endpoint = endpoint
            let first = BrowserTab(id: UUID())
            self.tabs = [first]
            self.selectedTabID = first.id
        }

        /// The selected tab.
        public var current: BrowserTab {
            get { tabs[id: selectedTabID] ?? tabs[0] }
            set { tabs[id: newValue.id] = newValue }
        }

        /// The open tabs as they're saved between launches.
        public var session: SavedSession {
            SavedSession(
                tabs: tabs.map {
                    SavedSession.Tab(id: $0.id, addressText: $0.addressText, url: $0.page?.url,
                                     markup: $0.page?.markup, back: $0.back, forward: $0.forward)
                },
                selectedTabID: selectedTabID)
        }

        /// Subfolders of `parent` (nil = top level), by name.
        public func folders(in parent: UUID?) -> [BookmarkFolder] {
            bookmarkFolders.filter { $0.parentID == parent }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        /// Bookmarks directly in `folder` (nil = top level), in the user's order.
        public func bookmarks(in folder: UUID?) -> [Bookmark] {
            bookmarks.filter { $0.folderID == folder }
        }

        /// "Parent / Child" for a folder, for pickers.
        public func folderPath(_ id: UUID) -> String {
            var names: [String] = []
            var next: UUID? = id
            var seen: Set<UUID> = []
            while let current = next, !seen.contains(current),
                  let folder = bookmarkFolders.first(where: { $0.id == current }) {
                seen.insert(current)
                names.insert(folder.name, at: 0)
                next = folder.parentID
            }
            return names.joined(separator: " / ")
        }

        public var isBookmarked: Bool {
            guard let url = current.page?.url else { return false }
            return bookmarks.contains { $0.url == url }
        }

        public func isConnected(_ entry: InterfaceEntry) -> Bool {
            endpoint.interfaces[entry.interfaceID] != nil
        }

        public func nodeName(_ hash: Data) -> String? {
            discoveredNodes.first { $0.destinationHash == hash }?.name
        }

        /// The node the selected tab is showing or loading.
        public var currentNode: Data? {
            (current.load?.url ?? current.page?.url)?.destinationHash
        }

        /// Whether "identify on connect" is on for the selected tab's node.
        public var identifiesToCurrentNode: Bool {
            currentNode.map(identifyNodes.contains) ?? false
        }

        /// The selected tab's title.
        public var pageTitle: String? { title(of: current) }

        /// The first heading's text, else the node's announced name, else the path.
        public func title(of tab: BrowserTab) -> String? {
            guard let page = tab.page else { return nil }
            for line in page.document.lines {
                guard case .heading = line.kind else { continue }
                let text = line.elements.compactMap { element -> String? in
                    if case let .text(s, _, _) = element { return s }
                    return nil
                }.joined().trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { return text }
            }
            return nodeName(page.url.destinationHash) ?? page.url.path
        }
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case endpoint(TransportEndpoint.Action)
        case task
        case becameActive
        case addressSubmitted
        case open(NomadURL)
        case openInNewTab(NomadURL)
        /// iOS handed the app a link in one of `NomadURL.deepLinkSchemes`: a valid one opens in
        /// a new tab, anything else is ignored.
        case openURL(URL)
        case newTabTapped
        case selectTab(UUID)
        case closeTab(UUID)
        case linkTapped(MicronLink)
        case backTapped
        case forwardTapped
        case reloadTapped
        case stopTapped
        /// Removes the page's bookmark, or bookmarks it at the top level.
        case bookmarkTapped
        case addBookmark(title: String, url: NomadURL, folderID: UUID?)
        case deleteBookmarks(folderID: UUID?, IndexSet)
        case moveBookmarks(folderID: UUID?, IndexSet, Int)
        case renameBookmark(id: UUID, title: String)
        case moveBookmark(id: UUID, folderID: UUID?)
        case deleteBookmark(id: UUID)
        case createFolder(name: String, parentID: UUID?)
        case renameFolder(id: UUID, name: String)
        /// Deletes the folder; its bookmarks and subfolders move up to its parent.
        case deleteFolder(id: UUID)
        case clearDiscoveredNodes
        case addInterface(name: String, host: String, port: Int)
        case deleteInterfaces(IndexSet)
        case setInterface(id: UUID, enabled: Bool)
        case wrapLinesToggled
        /// Turns "identify on connect" on or off for a node. Turning it on creates the user's
        /// identity if the device has none. Either way the open link to the node is closed, so
        /// the node sees the change from the first request of a fresh link.
        case setIdentify(node: Data, on: Bool)
        /// Creates the user's identity if the device has none.
        case createIdentityTapped
        /// Reads the identity again, after the Keychain couldn't be read.
        case reloadIdentity
        case pathTimedOut(tab: UUID, load: UUID)
        case fieldChanged(name: String, text: String)
        case radioSelected(name: String, value: String)
        case checkboxToggled(name: String, value: String)
        case dismissError
    }

    enum CancelID: Hashable { case pathTimeout(UUID) }

    @Dependency(\.continuousClock) var clock
    @Dependency(\.uuid) var uuid
    @Dependency(\.date.now) var now
    @Dependency(\.identityClient) var identityClient
    @Dependency(\.networkStampPolicy) var networkStampPolicy

    public init() {}

    public var body: some ReducerOf<Self> {
        CombineReducers {
            BindingReducer()
            Scope(state: \.endpoint, action: \.endpoint) { TransportEndpoint() }
            core
        }
        .onChange(of: \.session) { _, session in
            Reduce { state, _ in
                guard state.hasRestoredSession else { return .none }
                state.$savedSession.withLock { $0 = session }
                return .none
            }
        }
    }

    private var core: some ReducerOf<Self> {
        Reduce { state, action in
            let tabID = state.current.id
            switch action {
            case .binding:
                return .none

            case .task:
                // Stamp what we send (`NetworkStampPolicy`), set before the first dial below, so no
                // path request or link request goes out unstamped.
                if networkStampPolicy.stampsWhatWeSend {
                    state.endpoint.transport.stampPathRequests = true
                    state.endpoint.linkPlane.alwaysStampLinkRequests = true
                }
                // Read, never created here: an identity is only made when the user first uses one.
                state.identity = identityClient.load()
                let restored = restoreSession(&state)
                let dial = syncInterfaces(&state)
                // Nothing to restore (a fresh install): start on STRUDEL rather than a blank tab.
                // The interfaces aren't up yet; the path search is repeated when one connects.
                guard !restored else { return dial }
                return .concatenate(dial, navigate(&state, tab: state.current.id, to: DefaultPages.strudel,
                                                   data: Data(), navigation: .push))

            case let .endpoint(.tcpClients(.element(interface, .interface(.connectionEvent(.connected))))):
                // A path request sent before any interface was up went nowhere: ask again for
                // every tab still waiting on one.
                let waiting = tabs(state, where: { $0.phase == .findingPath })
                // A link request sent over this interface before it reconnected most likely went
                // into the socket it replaced: iOS closes sockets in the background without saying
                // so, and a link that brings the app back starts its load before the drop is
                // reported. Left alone it waits out its establishment deadline. Open the link
                // again, once per node. A tab can only be connecting over this interface if it was
                // up before, so a first connect reopens nothing.
                var stranded: [Data] = []
                for tab in state.tabs {
                    guard let load = tab.load, load.phase == .connecting,
                          state.endpoint.transport.learned[load.url.destinationHash]?.interfaceID == interface,
                          !stranded.contains(load.url.destinationHash)
                    else { continue }
                    stranded.append(load.url.destinationHash)
                }
                return .merge(waiting.map { connect(&state, tab: $0) }
                              + stranded.map { .send(.endpoint(.openLink(destinationHash: $0))) })

            case .becameActive:
                // The Keychain may have been locked at launch, or another app may have made the
                // shared identity since.
                if state.identity.identity == nil { state.identity = identityClient.load() }
                // Sockets die in the background; re-dial whichever enabled node is down.
                let down = state.endpoint.tcpClients.ids.filter { state.endpoint.interfaces[$0] == nil }
                let dials: [Effect<Action>] = down.map { .send(.endpoint(.tcpClients(.element(id: $0, action: .connect)))) }
                return .merge(dials)

            case .addressSubmitted:
                switch NomadURL.parse(state.current.addressText, relativeTo: state.current.page?.url.destinationHash) {
                case let .success(target):
                    return navigate(&state, tab: tabID, to: target.url, data: Self.requestData(for: target.vars),
                                    navigation: .push)
                case let .failure(error):
                    state.current.error = Self.message(for: error)
                    return .none
                }

            case let .openURL(url):
                guard case let .success(target) = NomadURL.parse(deepLink: url) else { return .none }
                // A link that launched the app can get here before `.task`. Restoring after the
                // tab is added would replace it with the saved tabs, so restore first.
                _ = restoreSession(&state)
                let id = addTab(&state)
                state.tab = .browser
                return navigate(&state, tab: id, to: target.url, data: Self.requestData(for: target.vars),
                                navigation: .push)

            case let .open(url):
                state.tab = .browser
                return navigate(&state, tab: tabID, to: url, data: Data(), navigation: .push)

            case let .openInNewTab(url):
                let id = addTab(&state)
                state.tab = .browser
                return navigate(&state, tab: id, to: url, data: Data(), navigation: .push)

            case .newTabTapped:
                _ = addTab(&state)
                state.tab = .browser
                return .none

            case let .selectTab(id):
                guard state.tabs[id: id] != nil else { return .none }
                state.selectedTabID = id
                state.isShowingTabs = false
                state.tab = .browser
                return .none

            case let .closeTab(id):
                guard let index = state.tabs.index(id: id) else { return .none }
                state.tabs.remove(at: index)
                if state.tabs.isEmpty {
                    let fresh = BrowserTab(id: uuid())
                    state.tabs.append(fresh)
                }
                if state.selectedTabID == id {
                    state.selectedTabID = state.tabs[min(index, state.tabs.count - 1)].id
                }
                return .cancel(id: CancelID.pathTimeout(id))

            case let .linkTapped(link):
                switch NomadURL.parse(link.target, relativeTo: state.current.page?.url.destinationHash) {
                case let .success(target):
                    let data = state.current.form.requestData(for: link, urlVars: target.vars)
                    return navigate(&state, tab: tabID, to: target.url, data: FormState.encode(data), navigation: .push)
                case let .failure(error):
                    state.current.error = Self.message(for: error)
                    return .none
                }

            case .backTapped:
                guard let target = state.current.back.last else { return .none }
                return navigate(&state, tab: tabID, to: target, data: Data(), navigation: .back)

            case .forwardTapped:
                guard let target = state.current.forward.last else { return .none }
                return navigate(&state, tab: tabID, to: target, data: Data(), navigation: .forward)

            case .reloadTapped:
                guard let url = state.current.page?.url ?? state.current.load?.url else { return .none }
                state.cache[url] = nil
                return navigate(&state, tab: tabID, to: url, data: Data(), navigation: .reload)

            case .stopTapped:
                // An in-flight request keeps its link busy until it answers or times out.
                state.current.load = nil
                state.current.addressText = state.current.page?.url.string ?? ""
                return .cancel(id: CancelID.pathTimeout(tabID))

            case .bookmarkTapped:
                guard let page = state.current.page else { return .none }
                let title = state.pageTitle ?? page.url.string
                state.$bookmarks.withLock { bookmarks in
                    if let index = bookmarks.firstIndex(where: { $0.url == page.url }) {
                        bookmarks.remove(at: index)
                    } else {
                        bookmarks.append(Bookmark(id: uuid(), title: title, url: page.url))
                    }
                }
                return .none

            case let .addBookmark(title, url, folderID):
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let bookmark = Bookmark(id: uuid(), title: trimmed.isEmpty ? url.string : trimmed, url: url,
                                        folderID: state.bookmarkFolders.contains { $0.id == folderID } ? folderID : nil)
                state.$bookmarks.withLock { $0.append(bookmark) }
                return .none

            case let .deleteBookmarks(folderID, offsets):
                let ids = Set(offsets.map { state.bookmarks(in: folderID)[$0].id })
                state.$bookmarks.withLock { $0.removeAll { ids.contains($0.id) } }
                return .none

            case let .moveBookmarks(folderID, offsets, destination):
                // Reorder the folder's bookmarks among themselves, keeping the slots they occupy
                // in the one stored list.
                var subset = state.bookmarks(in: folderID)
                subset.move(fromOffsets: offsets, toOffset: destination)
                state.$bookmarks.withLock { all in
                    let slots = all.indices.filter { all[$0].folderID == folderID }
                    for (slot, bookmark) in zip(slots, subset) { all[slot] = bookmark }
                }
                return .none

            case let .renameBookmark(id, title):
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .none }
                state.$bookmarks.withLock { all in
                    if let index = all.firstIndex(where: { $0.id == id }) { all[index].title = trimmed }
                }
                return .none

            case let .moveBookmark(id, folderID):
                guard folderID == nil || state.bookmarkFolders.contains(where: { $0.id == folderID }) else { return .none }
                state.$bookmarks.withLock { all in
                    guard let index = all.firstIndex(where: { $0.id == id }) else { return }
                    // To the end of the destination folder.
                    var bookmark = all.remove(at: index)
                    bookmark.folderID = folderID
                    all.append(bookmark)
                }
                return .none

            case let .deleteBookmark(id):
                state.$bookmarks.withLock { $0.removeAll { $0.id == id } }
                return .none

            case let .createFolder(name, parentID):
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                      parentID == nil || state.bookmarkFolders.contains(where: { $0.id == parentID })
                else { return .none }
                let folder = BookmarkFolder(id: uuid(), name: trimmed, parentID: parentID)
                state.$bookmarkFolders.withLock { $0.append(folder) }
                return .none

            case let .renameFolder(id, name):
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .none }
                state.$bookmarkFolders.withLock { all in
                    if let index = all.firstIndex(where: { $0.id == id }) { all[index].name = trimmed }
                }
                return .none

            case let .deleteFolder(id):
                guard let folder = state.bookmarkFolders.first(where: { $0.id == id }) else { return .none }
                state.$bookmarks.withLock { all in
                    for index in all.indices where all[index].folderID == id { all[index].folderID = folder.parentID }
                }
                state.$bookmarkFolders.withLock { all in
                    for index in all.indices where all[index].parentID == id { all[index].parentID = folder.parentID }
                    all.removeAll { $0.id == id }
                }
                return .none

            case .clearDiscoveredNodes:
                state.$discoveredNodes.withLock { $0.removeAll() }
                return .none

            case let .addInterface(name, host, port):
                let host = host.trimmingCharacters(in: .whitespaces)
                guard !host.isEmpty, UInt16(exactly: port) != nil else { return .none }
                let entry = InterfaceEntry(id: uuid(), name: name.isEmpty ? host : name, host: host, port: port)
                guard !state.interfaces.contains(where: { $0.interfaceID == entry.interfaceID }) else { return .none }
                state.$interfaces.withLock { $0.append(entry) }
                return syncInterfaces(&state)

            case let .deleteInterfaces(offsets):
                state.$interfaces.withLock { $0.remove(atOffsets: offsets) }
                return syncInterfaces(&state)

            case let .setInterface(id, enabled):
                state.$interfaces.withLock { entries in
                    if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].enabled = enabled }
                }
                return syncInterfaces(&state)

            case .wrapLinesToggled:
                state.$wrapLines.withLock { $0.toggle() }
                return .none

            case let .setIdentify(node, on):
                guard state.identifyNodes.contains(node) != on else { return .none }
                if on {
                    // First use is what creates the identity. Without one the setting stays off.
                    if state.identity.identity == nil { state.identity = identityClient.loadOrCreate() }
                    guard state.identity.identity != nil else {
                        if case let .unavailable(reason) = state.identity {
                            state.current.error = "Identify wasn't turned on, because your identity isn't available. \(reason)"
                        }
                        return .none
                    }
                    state.$identifyNodes.withLock { _ = $0.insert(node) }
                } else {
                    state.$identifyNodes.withLock { _ = $0.remove(node) }
                }
                return resetLink(&state, to: node)

            case .createIdentityTapped:
                if state.identity.identity == nil { state.identity = identityClient.loadOrCreate() }
                return .none

            case .reloadIdentity:
                state.identity = identityClient.load()
                return .none

            case let .pathTimedOut(tab, load):
                guard let current = state.tabs[id: tab]?.load, current.id == load, current.phase == .findingPath
                else { return .none }
                return fail(&state, tab: tab,
                            "No path to this node was found. It may be offline, or not reachable from the nodes you're connected to.")

            case let .fieldChanged(name, text):
                state.current.form.text[name] = text
                return .none

            case let .radioSelected(name, value):
                state.current.form.radio[name] = value
                return .none

            case let .checkboxToggled(name, value):
                let key = FormState.CheckKey(name: name, value: value)
                if state.current.form.checked.contains(key) {
                    state.current.form.checked.remove(key)
                } else {
                    state.current.form.checked.insert(key)
                }
                return .none

            case .dismissError:
                state.current.error = nil
                return .none

            case let .endpoint(.delegate(delegate)):
                return handle(delegate, &state)

            case .endpoint:
                return .none
            }
        }
    }

    // MARK: - Tabs

    /// Reopens the tabs saved at the last launch, once. A tab comes back with its page from the
    /// saved markup, without touching the network. True when there were tabs to reopen (or it
    /// already ran).
    private func restoreSession(_ state: inout State) -> Bool {
        guard !state.hasRestoredSession else { return true }
        state.hasRestoredSession = true
        let saved = state.savedSession
        guard !saved.tabs.isEmpty else { return false }
        let tabs = saved.tabs.map { saved -> BrowserTab in
            var tab = BrowserTab(id: saved.id)
            tab.addressText = saved.addressText
            tab.back = saved.back
            tab.forward = saved.forward
            if let url = saved.url, let markup = saved.markup {
                let document = MicronParser.parse(markup)
                tab.page = Page(url: url, markup: markup, document: document)
                tab.form = FormState(document: document)
            }
            return tab
        }
        state.tabs = IdentifiedArray(tabs, uniquingIDsWith: { first, _ in first })
        state.selectedTabID = saved.selectedTabID.flatMap { state.tabs[id: $0]?.id } ?? state.tabs[0].id
        return true
    }

    /// Appends an empty tab, selects it, and returns its id.
    private func addTab(_ state: inout State) -> UUID {
        let tab = BrowserTab(id: uuid())
        state.tabs.append(tab)
        state.selectedTabID = tab.id
        state.isShowingTabs = false
        return tab.id
    }

    /// Ids of the tabs whose load matches `predicate`, in tab order.
    private func tabs(_ state: State, where predicate: (Load) -> Bool) -> [UUID] {
        state.tabs.compactMap { tab in tab.load.map(predicate) == true ? tab.id : nil }
    }

    // MARK: - Loading

    private func navigate(_ state: inout State, tab id: UUID, to url: NomadURL, data: Data,
                          navigation: Load.Navigation) -> Effect<Action> {
        guard state.tabs[id: id] != nil else { return .none }
        state.tabs[id: id]?.error = nil
        state.tabs[id: id]?.addressText = url.string
        if url.isFile {
            state.tabs[id: id]?.load = nil
            state.tabs[id: id]?.error = "File downloads aren't supported yet."
            return .cancel(id: CancelID.pathTimeout(id))
        }
        // A request carrying data is never answered from the cache, and reload never reads it.
        if data.isEmpty, navigation != .reload, let cached = state.cache[url] {
            if now <= cached.expires {
                state.tabs[id: id]?.load = nil
                show(&state, tab: id, url: url, markup: cached.markup, navigation: navigation)
                return .cancel(id: CancelID.pathTimeout(id))
            }
            state.cache[url] = nil
        }
        state.tabs[id: id]?.load = Load(id: uuid(), url: url, requestData: data, navigation: navigation,
                                        phase: .connecting)
        return .concatenate(.cancel(id: CancelID.pathTimeout(id)), connect(&state, tab: id))
    }

    /// Advances a tab's load as far as what we know allows: request over an open link (or queue
    /// behind the request already on it), open a link over a known path, or ask for a path.
    private func connect(_ state: inout State, tab id: UUID) -> Effect<Action> {
        guard var load = state.tabs[id: id]?.load else { return .none }
        let destination = load.url.destinationHash

        if let linkID = state.activeLinks[destination],
           state.endpoint.links.contains(where: { $0.linkID == linkID && $0.status == .active }) {
            load.linkID = linkID
            if state.busyLinks.contains(linkID) {
                load.phase = .queued
                state.tabs[id: id]?.load = load
                return .none
            }
            state.tabs[id: id]?.load = load
            return request(&state, tab: id, over: linkID)
        }
        state.activeLinks[destination] = nil

        if state.endpoint.transport.reachableLearned(destination) != nil {
            // Another tab already opening a link to this node will share it.
            let alreadyOpening = state.tabs.contains {
                $0.id != id && $0.load?.phase == .connecting && $0.load?.url.destinationHash == destination
            }
            load.phase = .connecting
            load.linkID = nil
            state.tabs[id: id]?.load = load
            return alreadyOpening ? .none : .send(.endpoint(.openLink(destinationHash: destination)))
        }

        load.phase = .findingPath
        load.linkID = nil
        state.tabs[id: id]?.load = load
        let loadID = load.id
        return .merge(
            .send(.endpoint(.requestPath(destinationHash: destination))),
            .run { [clock] send in
                try await clock.sleep(for: Self.pathTimeout)
                await send(.pathTimedOut(tab: id, load: loadID))
            }
            .cancellable(id: CancelID.pathTimeout(id), cancelInFlight: true)
        )
    }

    /// Puts the tab's request on the wire over `linkID` and marks the link busy.
    private func request(_ state: inout State, tab id: UUID, over linkID: Data) -> Effect<Action> {
        guard var load = state.tabs[id: id]?.load else { return .none }
        load.phase = .requesting
        load.linkID = linkID
        state.tabs[id: id]?.load = load
        state.busyLinks.insert(linkID)
        return .send(.endpoint(.sendRequestOverLink(linkID: linkID, path: load.url.path, data: load.requestData)))
    }

    /// Keeps a page fetched without request data for as long as its `#!c=` header allows. A page
    /// that says not to cache also displaces any older copy.
    private func remember(_ markup: String, for url: NomadURL, _ state: inout State) {
        let now = now
        let lifetime = PageCache.lifetime(of: markup)
        // The cache only lives in memory; dropping what has expired keeps it from growing.
        state.cache = state.cache.filter { now <= $0.value.expires }
        state.cache[url] = lifetime > 0
            ? CachedPage(markup: markup, expires: now.addingTimeInterval(TimeInterval(lifetime)))
            : nil
    }

    /// The identify setting for `node` changed. What a node serves can depend on who asks, and
    /// it decides from the identity present on a link's first request, so: forget its cached
    /// pages, close the link (a link can't be un-identified), restart whatever was waiting on
    /// it over a fresh link, and reload the selected tab if it shows that node.
    private func resetLink(_ state: inout State, to node: Data) -> Effect<Action> {
        state.cache = state.cache.filter { $0.key.destinationHash != node }
        var effects: [Effect<Action>] = []
        if let linkID = state.activeLinks.removeValue(forKey: node) {
            state.busyLinks.remove(linkID)
            var restarts: [Effect<Action>] = []
            for id in tabs(state, where: { $0.linkID == linkID }) {
                guard let load = state.tabs[id: id]?.load else { continue }
                if load.isInFlight, !load.requestData.isEmpty {
                    // Already sent, and perhaps acted on: sending it again could submit a form twice.
                    restarts.append(fail(&state, tab: id,
                                         "The connection was restarted to change the identify setting before the node answered. Submit the form again if it didn't go through."))
                } else {
                    state.tabs[id: id]?.load?.linkID = nil
                    restarts.append(connect(&state, tab: id))
                }
            }
            effects.append(.concatenate(.send(.endpoint(.closeLink(linkID: linkID))), .merge(restarts)))
        }
        if state.current.load == nil, let url = state.current.page?.url, url.destinationHash == node {
            effects.append(navigate(&state, tab: state.current.id, to: url, data: Data(), navigation: .reload))
        }
        return .merge(effects)
    }

    /// The link's outstanding request is over: free the link and start the next queued tab.
    private func releaseLink(_ state: inout State, _ linkID: Data) -> Effect<Action> {
        state.busyLinks.remove(linkID)
        guard let next = tabs(state, where: { $0.linkID == linkID && $0.phase == .queued }).first
        else { return .none }
        return request(&state, tab: next, over: linkID)
    }

    /// The tab whose request owns `linkID`'s response, if one still waits for it.
    private func inFlightTab(_ state: State, on linkID: Data) -> UUID? {
        tabs(state, where: { $0.linkID == linkID && $0.isInFlight }).first
    }

    private func handle(_ delegate: TransportEndpoint.Action.Delegate, _ state: inout State) -> Effect<Action> {
        switch delegate {
        case let .pathLearned(destination, hops):
            recordNode(destination, hops: hops, &state)
            return continueTabs(waitingForPathTo: destination, &state)

        case let .pathConfirmed(destination, _):
            // The network answered a path request with an announce the transport has already
            // taken: a hub's cached copy, typically after a link timed out and the path was
            // forgotten. The route is back, so tabs waiting for it go on. It isn't the node
            // speaking, so it is not recorded as heard from.
            return continueTabs(waitingForPathTo: destination, &state)

        case let .linkEstablished(linkID, destination):
            let waiting = tabs(state, where: { $0.url.destinationHash == destination && $0.phase == .connecting })
            guard let first = waiting.first else { return .none }
            // Identify, when the user turned it on for this node, goes out once per link and
            // ahead of the first request: the node decides what to serve from the identity
            // present on that request. A node whose setting is off is never identified to.
            var identify: Effect<Action> = .none
            if state.identifyNodes.contains(destination) {
                if state.identity.identity == nil { state.identity = identityClient.load() }
                guard let identity = state.identity.identity else {
                    // Asking anonymously would show the page the user turned identify on to get
                    // past, with no sign of why. Nothing is sent on this link.
                    let reason = if case let .unavailable(reason) = state.identity { reason } else {
                        "This device has no identity yet. Create one under Network, or turn identify off for this node."
                    }
                    var effects: [Effect<Action>] = [.send(.endpoint(.closeLink(linkID: linkID)))]
                    for id in waiting {
                        effects.append(fail(&state, tab: id,
                                            "Identify is on for this node, but your identity isn't available, so nothing was requested. \(reason)"))
                    }
                    return .merge(effects)
                }
                identify = .send(.endpoint(.identifyOverLink(linkID: linkID, identity: identity)))
            }
            state.activeLinks[destination] = linkID
            for id in waiting.dropFirst() {
                state.tabs[id: id]?.load?.phase = .queued
                state.tabs[id: id]?.load?.linkID = linkID
            }
            return .concatenate(identify, request(&state, tab: first, over: linkID))

        case let .linkFailed(destination, reason):
            let waiting = tabs(state, where: { $0.url.destinationHash == destination && $0.phase == .connecting })
            guard !waiting.isEmpty else { return .none }
            var effects: [Effect<Action>] = []
            for id in waiting {
                switch reason {
                case .noPath, .pathStale:
                    state.endpoint.transport.learned[destination] = nil
                    effects.append(connect(&state, tab: id))
                case .establishmentTimedOut where state.tabs[id: id]?.load?.retriedPath == false:
                    // Likely a dead route: forget it and ask for a fresh one, once.
                    state.tabs[id: id]?.load?.retriedPath = true
                    state.endpoint.transport.learned[destination] = nil
                    effects.append(connect(&state, tab: id))
                case .establishmentTimedOut:
                    effects.append(fail(&state, tab: id, "The node didn't answer the connection request."))
                case .handshakeRejected:
                    effects.append(fail(&state, tab: id, "The node rejected the connection."))
                case .stampFailure:
                    // Nothing was sent: the node demands a link stamp we couldn't compute in time.
                    effects.append(fail(&state, tab: id, "The node requires more proof-of-work than this device could provide."))
                }
            }
            return .merge(effects)

        case let .linkClosed(linkID, _):
            if let destination = state.activeLinks.first(where: { $0.value == linkID })?.key {
                state.activeLinks[destination] = nil
            }
            state.busyLinks.remove(linkID)
            var effects: [Effect<Action>] = []
            for id in tabs(state, where: { $0.linkID == linkID }) {
                if state.tabs[id: id]?.load?.phase == .queued {
                    // It never sent anything; try again over a fresh link.
                    state.tabs[id: id]?.load?.linkID = nil
                    effects.append(connect(&state, tab: id))
                } else {
                    effects.append(fail(&state, tab: id, "The connection to the node closed before the page arrived."))
                }
            }
            return .merge(effects)

        case let .requestFailed(linkID, _):
            var effects: [Effect<Action>] = []
            if let id = inFlightTab(state, on: linkID) {
                effects.append(fail(&state, tab: id, "The node didn't answer the page request."))
            }
            effects.append(releaseLink(&state, linkID))
            return .merge(effects)

        case let .resourceProgress(linkID, _, role, done, total, _, _):
            guard role == .receiver, total > 0, let id = inFlightTab(state, on: linkID) else { return .none }
            state.tabs[id: id]?.load?.phase = .receiving(min(1, Double(done) / Double(total)))
            return .none

        case let .responseReceived(linkID, _, data):
            var effects: [Effect<Action>] = []
            if let id = inFlightTab(state, on: linkID), let load = state.tabs[id: id]?.load {
                if let bytes = Self.pageBytes(from: data) {
                    state.tabs[id: id]?.load = nil
                    let markup = String(decoding: bytes, as: UTF8.self)
                    if load.requestData.isEmpty { remember(markup, for: load.url, &state) }
                    show(&state, tab: id, url: load.url, markup: markup, navigation: load.navigation)
                } else {
                    effects.append(fail(&state, tab: id, "The node sent an empty or unreadable response."))
                }
            }
            effects.append(releaseLink(&state, linkID))
            return .merge(effects)

        default:
            return .none
        }
    }

    private func show(_ state: inout State, tab id: UUID, url: NomadURL, markup: String,
                      navigation: Load.Navigation) {
        guard var tab = state.tabs[id: id] else { return }
        let current = tab.page?.url
        switch navigation {
        case .push:
            if let current, current != url { tab.back.append(current) }
            tab.forward.removeAll()
        case .back:
            if !tab.back.isEmpty { tab.back.removeLast() }
            if let current { tab.forward.append(current) }
        case .forward:
            if !tab.forward.isEmpty { tab.forward.removeLast() }
            if let current { tab.back.append(current) }
        case .reload:
            break
        }
        let document = MicronParser.parse(markup)
        tab.page = Page(url: url, markup: markup, document: document)
        tab.form = FormState(document: document)
        tab.addressText = url.string
        state.tabs[id: id] = tab
    }

    private func fail(_ state: inout State, tab id: UUID, _ message: String) -> Effect<Action> {
        guard var tab = state.tabs[id: id] else { return .none }
        tab.load = nil
        tab.error = message
        tab.addressText = tab.page?.url.string ?? tab.addressText
        state.tabs[id: id] = tab
        return .cancel(id: CancelID.pathTimeout(id))
    }

    /// The response's msgpack value → page bytes. NomadNet nodes answer with `bin`.
    static func pageBytes(from response: Data) -> Data? {
        switch MsgPack.decodeValue(response) {
        case let .bin(bytes)?: return bytes
        case let .string(text)?: return Data(text.utf8)
        default: return nil
        }
    }

    /// The request body for an address typed or linked with a `` `k=v `` suffix: each var goes
    /// out as `var_<key>`, as NomadNet sends them.
    static func requestData(for vars: [String: String]) -> Data {
        FormState.encode(vars.isEmpty ? nil
            : Dictionary(uniqueKeysWithValues: vars.map { ("var_" + $0.key, $0.value) }))
    }

    static func message(for error: NomadURL.ParseError) -> String {
        switch error {
        case .malformed: "That isn't a valid node address. Use a 32-character hash, optionally followed by :/page/name.mu"
        case let .unsupported(what): "\(what.prefix(1).uppercased() + what.dropFirst()) aren't supported yet."
        }
    }

    // MARK: - Discovery

    /// A path to `destination` is known now: every tab looking for one stops its path timeout and
    /// connects.
    private func continueTabs(waitingForPathTo destination: Data, _ state: inout State) -> Effect<Action> {
        let waiting = tabs(state, where: { $0.url.destinationHash == destination && $0.phase == .findingPath })
        return .merge(waiting.map { id in
            .concatenate(.cancel(id: CancelID.pathTimeout(id)), connect(&state, tab: id))
        })
    }

    /// Remembers `destination` if it's a NomadNet node (its hash is the `nomadnetwork.node`
    /// destination of the identity that announced it).
    private func recordNode(_ destination: Data, hops: UInt8, _ state: inout State) {
        guard let learned = state.endpoint.learned[destination] else { return }
        let expected = Destination.hash(identityHash: learned.identity.hash, appName: Self.appName, aspects: Self.aspects)
        guard expected == destination else { return }
        let announced = learned.appData.flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (announced?.isEmpty == false ? announced : nil) ?? String(destination.hex.prefix(8))
        let node = DiscoveredNode(destinationHash: destination, name: name, hops: Int(hops), lastHeard: now)
        state.$discoveredNodes.withLock { nodes in
            if let index = nodes.firstIndex(where: { $0.destinationHash == destination }) {
                nodes[index] = node
            } else {
                nodes.append(node)
            }
        }
    }

    // MARK: - Interfaces

    /// Makes the endpoint's TCP clients match the enabled entries: dial new ones, drop stale ones.
    private func syncInterfaces(_ state: inout State) -> Effect<Action> {
        let wanted = state.interfaces.filter(\.enabled)
        let wantedIDs = Set(wanted.map(\.interfaceID))
        let stale = state.endpoint.tcpClients.ids.filter { !wantedIDs.contains($0) }
        var added: [InterfaceID] = []
        for entry in wanted where state.endpoint.tcpClients[id: entry.interfaceID] == nil {
            guard let port = UInt16(exactly: entry.port) else { continue }
            state.endpoint.tcpClients.append(
                TCPEndpoint.State(host: entry.host, port: port, reconnectOnDrop: true, interfaceID: entry.interfaceID))
            added.append(entry.interfaceID)
        }
        let removals: [Effect<Action>] = stale.map { .send(.endpoint(.removeTCPClient($0))) }
        let dials: [Effect<Action>] = added.map { .send(.endpoint(.tcpClients(.element(id: $0, action: .connect)))) }
        return .concatenate(.merge(removals), .merge(dials))
    }
}
