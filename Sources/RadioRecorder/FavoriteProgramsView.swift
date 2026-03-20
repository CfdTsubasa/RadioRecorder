import SwiftUI

struct FavoriteProgramsView: View {
    @EnvironmentObject var store: RadioStore

    // Calendar.weekday: 1=日, 2=月, ..., 7=土
    private static let weekdayNames: [Int: String] = [
        2: "月曜日", 3: "火曜日", 4: "水曜日", 5: "木曜日",
        6: "金曜日", 7: "土曜日", 1: "日曜日", 0: "曜日不明",
    ]
    // 月曜始まり、不明を末尾
    private static let weekdayOrder = [2, 3, 4, 5, 6, 7, 1, 0]

    var grouped: [(weekday: Int, name: String, programs: [FavoriteProgram])] {
        let dict = Dictionary(grouping: store.favoritePrograms, by: \.weekday)
        return Self.weekdayOrder.compactMap { day -> (Int, String, [FavoriteProgram])? in
            guard let progs = dict[day], !progs.isEmpty else { return nil }
            let sorted = progs.sorted { $0.startTime < $1.startTime }
            return (day, Self.weekdayNames[day] ?? "不明", sorted)
        }
    }

    var body: some View {
        if store.favoritePrograms.isEmpty {
            emptyState
        } else {
            favoritesList
        }
    }

    private var favoritesList: some View {
        List {
            ForEach(grouped, id: \.weekday) { group in
                favSection(group)
            }
        }
        .listStyle(.inset)
        .navigationTitle("お気に入り番組")
    }

    private func favSection(_ group: (weekday: Int, name: String, programs: [FavoriteProgram])) -> some View {
        Section(group.name) {
            ForEach(group.programs) { fav in
                FavProgramRow(fav: fav)
            }
            .onDelete { offsets in
                let ids = Set(offsets.map { group.programs[$0].id })
                store.favoritePrograms.removeAll { ids.contains($0.id) }
                store.saveFavoriteProgramsPublic()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "bookmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("お気に入り番組がありません")
                .foregroundStyle(.secondary)
            Text("番組詳細の「お気に入り番組」ボタンで登録できます")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FavProgramRow: View {
    @EnvironmentObject var store: RadioStore
    let fav: FavoriteProgram

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(fav.programTitle).font(.body)
                HStack(spacing: 6) {
                    if !fav.startTime.isEmpty {
                        Text(fav.startTime).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(fav.stationName).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("番組表へ") {
                if let s = store.stations.first(where: { $0.id == fav.stationId }) {
                    store.selectStation(s)
                }
            }
            .font(.caption)
            .buttonStyle(.borderless)
        }
    }
}
