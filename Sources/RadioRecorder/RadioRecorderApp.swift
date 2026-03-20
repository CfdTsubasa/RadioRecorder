import SwiftUI

@main
struct RadioRecorderApp: App {
    @StateObject private var store = RadioStore.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onAppear {
                    store.loadStations()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
    }
}
