import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

struct RootView: View {
    @Bindable var store: StoreOf<BrowserFeature>

    var body: some View {
        TabView(selection: $store.tab) {
            BrowserView(store: store)
                .tabItem { Label("Browse", systemImage: "globe") }
                .tag(BrowserFeature.Tab.browser)
            BookmarksView(store: store)
                .tabItem { Label("Bookmarks", systemImage: "bookmark") }
                .tag(BrowserFeature.Tab.bookmarks)
            DiscoverView(store: store)
                .tabItem { Label("Discover", systemImage: "dot.radiowaves.left.and.right") }
                .tag(BrowserFeature.Tab.discover)
            InterfacesView(store: store)
                .tabItem { Label("Network", systemImage: "network") }
                .tag(BrowserFeature.Tab.interfaces)
        }
    }
}
