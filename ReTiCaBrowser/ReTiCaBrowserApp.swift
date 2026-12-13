import ComposableArchitecture
import ReTiCaBrowserCore
import SwiftUI

@main
struct ReTiCaBrowserApp: App {
    @MainActor static let store = Store(initialState: BrowserFeature.State()) { BrowserFeature() }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(store: Self.store)
                .task { Self.store.send(.task) }
                .onOpenURL { Self.store.send(.openURL($0)) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Self.store.send(.becameActive) }
                }
        }
    }
}
