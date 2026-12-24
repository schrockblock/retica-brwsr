import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct InterfacesView: View {
    let store: StoreOf<BrowserFeature>
    @State private var name = ""
    @State private var host = ""
    @State private var port = "4242"
    @State private var copied = false
    @State private var isConfirmingCreate = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(store.interfaces) { entry in
                        HStack {
                            Circle()
                                .fill(!entry.enabled ? Color.gray : store.state.isConnected(entry) ? .green : .orange)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                Text("\(entry.host):\(String(entry.port))")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("Enabled", isOn: Binding(
                                get: { entry.enabled },
                                set: { store.send(.setInterface(id: entry.id, enabled: $0)) }))
                                .labelsHidden()
                                #if os(macOS)
                                .toggleStyle(.switch)
                                #endif
                        }
                        .macContextMenu {
                            Button(role: .destructive) {
                                if let index = store.interfaces.firstIndex(where: { $0.id == entry.id }) {
                                    store.send(.deleteInterfaces(IndexSet(integer: index)))
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { store.send(.deleteInterfaces($0)) }
                } header: {
                    Text("TCP nodes")
                } footer: {
                    Text("Green: connected. Orange: connecting. The browser reaches NomadNet nodes through these Reticulum transport nodes.\(DeviceWording.deleteNode)")
                }

                Section("Add a node") {
                    TextField("Name (optional)", text: $name)
                    TextField("Host", text: $host)
                        .plainTextEntry()
                        .platformKeyboard(.url)
                    TextField("Port", text: $port)
                        .platformKeyboard(.numberPad)
                    Button("Add") {
                        guard let portNumber = Int(port) else { return }
                        store.send(.addInterface(name: name, host: host, port: portNumber))
                        name = ""; host = ""; port = "4242"
                    }
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || Int(port) == nil)
                }

                Section("Status") {
                    LabeledContent("Known paths", value: "\(store.endpoint.learned.count)")
                    LabeledContent("NomadNet nodes heard", value: "\(store.discoveredNodes.count)")
                    LabeledContent("Open links", value: "\(store.endpoint.links.count)")
                }

                identitySection
                if !store.identifyNodes.isEmpty { identifiedNodesSection }
            }
            .scrollingFormStyle()
            .navigationTitle("Network")
            .confirmationDialog("Create an identity?", isPresented: $isConfirmingCreate, titleVisibility: .visible) {
                Button("Create Identity") { store.send(.createIdentityTapped) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(IdentityCopy.creating)
            }
        }
    }

    @ViewBuilder
    private var identitySection: some View {
        Section {
            switch store.identity {
            case let .loaded(identity):
                let hash = identity.hash.hex
                Text(hash)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("identity-hash")
                Button {
                    Pasteboard.copy(hash)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Identity Hash", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            case .absent:
                Text("This device has no identity yet. One is created the first time you identify to a node.")
                    .foregroundStyle(.secondary)
                Button {
                    isConfirmingCreate = true
                } label: {
                    Label("Create Identity", systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
            case let .unavailable(reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.footnote)
                Button {
                    store.send(.reloadIdentity)
                } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        } header: {
            Text("Your identity")
        } footer: {
            Text(IdentityCopy.about)
        }
    }

    private var identifiedNodesSection: some View {
        // Sorted by address, so the rows keep their places as names are learned.
        let nodes = store.identifyNodes.sorted { $0.hex < $1.hex }
        return Section {
            ForEach(nodes, id: \.self) { node in
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.state.nodeName(node) ?? "Unnamed node")
                    Text(node.hex)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .macContextMenu {
                    Button { store.send(.setIdentify(node: node, on: false)) } label: {
                        Label("Stop Identifying", systemImage: "person.badge.minus")
                    }
                }
            }
            .onDelete { offsets in
                for index in offsets { store.send(.setIdentify(node: nodes[index], on: false)) }
            }
        } header: {
            Text("Nodes you identify to")
        } footer: {
            Text(DeviceWording.stopIdentifying)
        }
    }
}

/// Wording shared by the places that explain the identity.
enum IdentityCopy {
    static let about = "Your identity hash is what a node's owner adds to let you in, for example to a blog's list of authors. A node sees it only if you turn on Identify to This Node for that node; it is off for every node until you do. This is the same identity your other Reticulum apps on this device use, so a node you identify to can connect your visits with your address in those apps."

    static let creating = "This device has no Reticulum identity yet. One will be created and kept in the keychain, where your other Reticulum apps on this device share it. A node you identify to learns your identity hash and can recognise you on every visit."
}
