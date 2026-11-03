import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct DiscoverView: View {
    let store: StoreOf<BrowserFeature>

    private var nodes: [DiscoveredNode] {
        store.discoveredNodes.sorted { $0.lastHeard > $1.lastHeard }
    }

    private var connectedCount: Int {
        store.interfaces.filter { store.state.isConnected($0) }.count
    }

    var body: some View {
        NavigationStack {
            Group {
                if nodes.isEmpty {
                    ContentUnavailableView {
                        Label("No nodes heard yet", systemImage: "dot.radiowaves.left.and.right")
                    } description: {
                        Text(connectedCount == 0
                             ? "Not connected to any Reticulum node. Check the Network tab."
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
                                UIPasteboard.general.string = node.destinationHash.hex
                            } label: {
                                Label("Copy Address", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Discover")
            .toolbar {
                if !nodes.isEmpty {
                    Button("Clear") { store.send(.clearDiscoveredNodes) }
                }
            }
        }
    }
}
