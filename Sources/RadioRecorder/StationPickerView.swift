import SwiftUI

/// サイドバー: 局一覧（検索 + お気に入りフィルター）
struct StationSidebarView: View {
    @EnvironmentObject var store: RadioStore
    @Binding var showFavoritePrograms: Bool
    @State private var searchText = ""
    @State private var favOnly = false

    private static let favoritesTag = "___FAVORITES___"

    private var displayed: [Station] {
        let base = favOnly ? store.favorites : store.stations
        guard !searchText.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.id.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List(
            selection: Binding<String?>(
                get: { showFavoritePrograms ? Self.favoritesTag : store.selectedStation?.id },
                set: { val in
                    if val == Self.favoritesTag {
                        showFavoritePrograms = true
                    } else if let id = val {
                        showFavoritePrograms = false
                        if let s = store.stations.first(where: { $0.id == id }) {
                            store.selectStation(s)
                        }
                    }
                }
            )
        ) {
            // お気に入り番組エントリー
            Label {
                HStack {
                    Text("お気に入り番組")
                    if !store.favoritePrograms.isEmpty {
                        Text("\(store.favoritePrograms.count)")
                            .font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .cornerRadius(4)
                    }
                }
            } icon: {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(Color.accentColor)
            }
            .tag(Self.favoritesTag)

            Divider()

            Section("ラジオ局") {
                ForEach(displayed) { station in
                    SidebarStationRow(station: station)
                        .tag(station.id)
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $searchText, prompt: "局を検索")
        .navigationTitle("ラジオ局")
        .toolbar {
            ToolbarItem {
                Button {
                    favOnly.toggle()
                } label: {
                    Image(systemName: favOnly ? "star.fill" : "star")
                        .foregroundStyle(favOnly ? .yellow : .secondary)
                }
                .help(favOnly ? "すべての局を表示" : "お気に入りのみ表示")
            }
            ToolbarItem {
                Button { store.loadStations() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("再読み込み")
                .disabled(store.isLoadingStations)
            }
        }
        .overlay {
            if store.isLoadingStations {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if displayed.isEmpty {
                emptyState
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: store.stations.isEmpty
                  ? "antenna.radiowaves.left.and.right.slash"
                  : "magnifyingglass")
                .foregroundStyle(.secondary)
            Text(store.stations.isEmpty ? "局を取得できませんでした" : "該当なし")
                .font(.caption)
                .foregroundStyle(.secondary)
            if store.stations.isEmpty {
                Button("再読み込み") { store.loadStations() }
                    .font(.caption)
            }
        }
    }
}

private struct SidebarStationRow: View {
    @EnvironmentObject var store: RadioStore
    let station: Station

    var body: some View {
        HStack(spacing: 8) {
            if let logoURL = station.logoURL, let url = URL(string: logoURL) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFit()
                } placeholder: {
                    Color.secondary.opacity(0.15)
                }
                .frame(width: 44, height: 44)
                .cornerRadius(7)
            } else {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Text(String(station.name.prefix(2)))
                            .font(.caption).fontWeight(.bold)
                    )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(station.name).font(.body).lineLimit(1)
                Text(station.id).font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                store.toggleFavorite(station)
            } label: {
                Image(systemName: store.isFavorite(station) ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(store.isFavorite(station) ? .yellow : .secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }
}
