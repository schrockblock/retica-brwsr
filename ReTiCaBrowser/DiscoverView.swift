import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// The Discover tab on iPhone. The Mac shows `DiscoverList` in the window's sidebar instead.
struct DiscoverView: View {
    let store: StoreOf<BrowserFeature>

    var body: some View {
        NavigationStack {
            DiscoverList(store: store)
                .navigationTitle("Discover")
                .toolbar {
                    if !store.discoveredNodes.isEmpty {
                        Button("Clear") { store.send(.clearDiscoveredNodes) }
                    }
                }
        }
    }
}

/// The NomadNet nodes heard announcing, most recent first.
struct DiscoverList: View {
    let store: StoreOf<BrowserFeature>

    private var nodes: [DiscoveredNode] {
        store.discoveredNodes.sorted { $0.lastHeard > $1.lastHeard }
    }

    private var connectedCount: Int {
        store.interfaces.filter { store.state.isConnected($0) }.count
    }

    var body: some View {
        if nodes.isEmpty {
            ContentUnavailableView {
                Label("No nodes heard yet", systemImage: "dot.radiowaves.left.and.right")
            } description: {
                Text(connectedCount == 0
                     ? DeviceWording.notConnected
                     : "Listening for NomadNet node announces. Nodes announce periodically, so this can take a while.")
            }
        } else {
            List(nodes) { node in
                Button {
                    store.send(.open(NomadURL(destinationHash: node.destinationHash)))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.name).foregroundStyle(.primary)
                        Text(node.destinationHash.hex)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 8) {
                            Text(node.hops == 1 ? "1 hop" : "\(node.hops) hops")
                            Text(node.lastHeard, style: .relative) + Text(" ago")
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        store.send(.openInNewTab(NomadURL(destinationHash: node.destinationHash)))
                    } label: {
                        Label("Open in New Tab", systemImage: "plus.square.on.square")
                    }
                    Button {
                        Pasteboard.copy(node.destinationHash.hex)
                    } label: {
                        Label("Copy Address", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }
}
