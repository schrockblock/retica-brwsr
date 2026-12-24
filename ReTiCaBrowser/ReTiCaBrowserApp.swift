import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

@main
struct ReTiCaBrowserApp: App {
    @MainActor static let store = Store(initialState: BrowserFeature.State()) { BrowserFeature() }
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @MainActor static let requests = BrowserRequests()
    #endif

    var body: some Scene {
        #if os(iOS)
        WindowGroup {
            root
        }
        #elseif os(macOS)
        // One window: every window would share the one store, whose tabs are the window's tabs.
        // Tabs live in the window's own tab strip, not in separate windows.
        Window("ReticaBrwsr", id: mainWindowID) {
            root
                .environment(Self.requests)
        }
        .defaultSize(MainWindowSize.initial)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            BrowserCommands(store: Self.store, requests: Self.requests)
        }

        // The iPhone's Network tab: the nodes to dial, status and the identity.
        Settings {
            InterfacesView(store: Self.store)
                .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 680)
        }
        #endif
    }

    private var root: some View {
        Group {
            #if os(iOS)
            RootView(store: Self.store)
            #else
            MacRootView(store: Self.store)
            #endif
        }
        .task { Self.store.send(.task) }
        .onOpenURL { Self.store.send(.openURL($0)) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Self.store.send(.becameActive) }
        }
    }
}
