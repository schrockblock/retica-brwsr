import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// The open tabs: tap one to switch to it, swipe or tap ✕ to close, + for a new one.
struct TabSwitcherView: View {
    let store: StoreOf<BrowserFeature>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.tabs) { tab in
                    row(tab)
                }
                .onDelete { offsets in
                    for id in offsets.map({ store.tabs[$0].id }) { store.send(.closeTab(id)) }
                }
            }
            .navigationTitle(store.tabs.count == 1 ? "1 Tab" : "\(store.tabs.count) Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { store.send(.newTabTapped) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New Tab")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ tab: BrowserTab) -> some View {
        let selected = tab.id == store.selectedTabID
        return HStack(spacing: 12) {
            Button {
                store.send(.selectTab(tab.id))
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: tab.load != nil ? "arrow.triangle.2.circlepath" : "doc.text")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.state.title(of: tab) ?? (tab.load != nil ? "Loading…" : "New Tab"))
                            .fontWeight(selected ? .semibold : .regular)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let url = tab.page?.url ?? tab.load?.url {
                            Text(url.string)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                store.send(.closeTab(tab.id))
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Tab")
        }
        .listRowBackground(selected ? Color.accentColor.opacity(0.12) : nil)
    }
}
