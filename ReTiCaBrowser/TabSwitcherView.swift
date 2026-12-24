import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// The open tabs: tap one to switch to it, swipe or tap ✕ to close, + for a new one. A sheet on
/// iPhone; on the Mac, the popover from the toolbar's Show All Tabs button.
struct TabSwitcherView: View {
    let store: StoreOf<BrowserFeature>
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        store.tabs.count == 1 ? "1 Tab" : "\(store.tabs.count) Tabs"
    }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            list
                .navigationTitle(title)
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .barLeading) {
                        Button { store.send(.newTabTapped) } label: { Image(systemName: "plus") }
                            .accessibilityLabel("New Tab")
                    }
                    ToolbarItem(placement: .barTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        #else
        // A popover draws no navigation bar, so the title and + sit in a header of their own.
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button { store.send(.newTabTapped) } label: { Label("New Tab", systemImage: "plus") }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("New tab (⌘T)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            list
        }
        .frame(width: 360, height: min(480, 64 + CGFloat(store.tabs.count) * 44))
        #endif
    }

    private var list: some View {
        List {
            ForEach(store.tabs) { tab in
                row(tab)
            }
            .onDelete { offsets in
                for id in offsets.map({ store.tabs[$0].id }) { store.send(.closeTab(id)) }
            }
        }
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
