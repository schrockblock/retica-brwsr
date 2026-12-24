#if os(macOS)
import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

/// Safari's tab bar: one button per open tab along the top of the page, sharing the width
/// equally until each is at its narrowest, then scrolling. Click a tab to show it; its ✕ (shown
/// on hover and on the current tab) closes it; + at the end opens a new one.
struct TabStrip: View {
    let store: StoreOf<BrowserFeature>
    @Environment(BrowserRequests.self) private var requests

    static let height: CGFloat = 30
    static let minTabWidth: CGFloat = 130
    static let maxTabWidth: CGFloat = 260

    var body: some View {
        HStack(spacing: 0) {
            GeometryReader { geometry in
                let width = min(Self.maxTabWidth,
                                max(Self.minTabWidth, geometry.size.width / CGFloat(max(1, store.tabs.count))))
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(store.tabs) { tab in
                                TabStripItem(store: store, tab: tab)
                                    .frame(width: width)
                                    .id(tab.id)
                                Divider()
                            }
                        }
                        .frame(height: Self.height)
                    }
                    .onChange(of: store.selectedTabID) { _, id in
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                    }
                }
            }
            Button {
                store.send(.newTabTapped)
                requests.requestFocusAddress()
            } label: {
                Image(systemName: "plus")
                    .frame(width: Self.height, height: Self.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("New tab (⌘T)")
            .accessibilityLabel("New Tab")
        }
        .frame(height: Self.height)
        .background(.bar)
    }
}

private struct TabStripItem: View {
    let store: StoreOf<BrowserFeature>
    let tab: BrowserTab
    @State private var hovering = false

    private var selected: Bool { tab.id == store.selectedTabID }

    private var title: String {
        store.state.title(of: tab) ?? (tab.load != nil ? "Loading…" : "New Tab")
    }

    private var address: String? { (tab.page?.url ?? tab.load?.url)?.string }

    var body: some View {
        // A button, not a tap gesture, so VoiceOver and keyboard access can choose a tab too. The
        // close button sits over its leading edge rather than inside its label, so a click on ✕
        // closes the tab instead of selecting it.
        ZStack(alignment: .leading) {
            Button {
                store.send(.selectTab(tab.id))
            } label: {
                HStack(spacing: 6) {
                    Color.clear.frame(width: 16, height: 16)
                    if tab.load != nil {
                        ProgressView().controlSize(.mini)
                    }
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])

            Button {
                store.send(.closeTab(tab.id))
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .background(hovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(hovering || selected ? 1 : 0)
            .padding(.leading, 8)
            .help("Close tab (⌘W)")
            .accessibilityLabel("Close Tab")
        }
        .background(background)
        .onHover { hovering = $0 }
        .help(address.map { "\(title)\n\($0)" } ?? title)
        .contextMenu {
            Button("Close Tab") { store.send(.closeTab(tab.id)) }
            Button("Close Other Tabs") {
                for other in store.tabs where other.id != tab.id { store.send(.closeTab(other.id)) }
            }
            .disabled(store.tabs.count < 2)
            if let address {
                Divider()
                Button("Copy Address") { Pasteboard.copy(address) }
            }
        }
    }

    private var background: Color {
        if selected { return Color(nsColor: .controlBackgroundColor) }
        return hovering ? Color.primary.opacity(0.05) : .clear
    }
}
#endif
