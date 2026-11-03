import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct InterfacesView: View {
    let store: StoreOf<BrowserFeature>
    @State private var name = ""
    @State private var host = ""
    @State private var port = "4242"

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
                        }
                    }
                    .onDelete { store.send(.deleteInterfaces($0)) }
                } header: {
                    Text("TCP nodes")
                } footer: {
                    Text("Green: connected. Orange: connecting. The browser reaches NomadNet nodes through these Reticulum transport nodes.")
                }

                Section("Add a node") {
                    TextField("Name (optional)", text: $name)
                    TextField("Host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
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
            }
            .navigationTitle("Network")
        }
    }
}
