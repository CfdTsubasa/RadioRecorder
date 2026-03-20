import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: RadioStore
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var showSettings = false
    @State private var showFavoritePrograms = false

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                // Column 1: Station list
                StationSidebarView(showFavoritePrograms: $showFavoritePrograms)
                    .navigationSplitViewColumnWidth(min: 160, ideal: 210, max: 260)
            } content: {
                // Column 2: Program list or Favorites
                if showFavoritePrograms {
                    FavoriteProgramsView()
                        .navigationSplitViewColumnWidth(min: 280, ideal: 360)
                } else {
                    ProgramListView()
                        .navigationSplitViewColumnWidth(min: 240, ideal: 290)
                }
            } detail: {
                // Column 3: Program detail
                ProgramDetailCard()
            }
            // Station selected from FavoriteProgramsView → switch to program list
            .onChange(of: store.selectedStation) {
                if store.selectedStation != nil { showFavoritePrograms = false }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .help("設定")
                }
            }

            // Always-visible recording jobs bar
            if !store.recordingJobs.isEmpty {
                RecordingJobsBar()
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .environmentObject(store)
        }
    }
}

private struct SettingsSheet: View {
    @EnvironmentObject var store: RadioStore
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("設定")
                    .font(.headline)
                Spacer()
                Button("閉じる") { dismiss() }
                    .buttonStyle(.borderless)
            }
            .padding()
            .background(.bar)
            Divider()
            SettingsView()
        }
        .frame(width: 480, height: 380)
    }
}
