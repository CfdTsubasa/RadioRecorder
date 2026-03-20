import SwiftUI
import AVKit

struct ProgramDetailCard: View {
    @EnvironmentObject var store: RadioStore
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var isLoading = false
    @State private var errorMsg: String?

    private var program: Program? { store.selectedProgram }
    private var station: Station? { store.selectedStation }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let program = program {
                    programContent(program)
                } else {
                    placeholder
                }
            }
            .padding()
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .onChange(of: store.selectedProgram) { stopPlayer() }
    }

    @ViewBuilder
    private func programContent(_ program: Program) -> some View {
        // Status badge
        statusBadge(program)

        // Time
        Text(program.formattedTime)
            .font(.caption)
            .foregroundStyle(.secondary)

        // Title
        Text(program.title)
            .font(.title2)
            .fontWeight(.bold)

        // Performer
        if !program.performer.isEmpty {
            Label(program.performer, systemImage: "person")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }

        Divider()

        // Action buttons
        actionButtons(program)

        // Error
        if let err = errorMsg {
            Text(err)
                .font(.caption)
                .foregroundStyle(.red)
        }

        Divider()

        // Info (HTML rendered)
        if !program.info.isEmpty {
            HTMLView(html: program.info)
                .frame(minHeight: 80, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func statusBadge(_ program: Program) -> some View {
        let (label, color): (String, Color) = program.isPast
            ? ("タイムフリー", .blue)
            : program.isLive
            ? ("放送中", .red)
            : ("予約可", .orange)

        Text(label)
            .font(.caption2)
            .fontWeight(.semibold)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .cornerRadius(4)
    }

    @ViewBuilder
    private func actionButtons(_ program: Program) -> some View {
        HStack(spacing: 12) {
            // Play/Stop
            Button {
                isPlaying ? stopPlayer() : playProgram(program)
            } label: {
                Label(
                    isPlaying ? "停止" : "再生",
                    systemImage: isPlaying ? "stop.fill" : "play.fill"
                )
            }
            .disabled(isLoading)

            // Record
            let isRecording = store.recordingJobs.contains { job in
                guard job.programTitle == program.title else { return false }
                if case .running = job.status { return true }
                return false
            }

            Button {
                store.startRecording(program: program)
            } label: {
                Label(isRecording ? "録音中" : "録音", systemImage: "record.circle")
            }
            .disabled(program.isFuture || isRecording)

            // Station favorite
            if let station = station {
                Button {
                    store.toggleFavorite(station)
                } label: {
                    Label(
                        store.isFavorite(station) ? "登録済み" : "マイラジオ",
                        systemImage: store.isFavorite(station) ? "star.fill" : "star"
                    )
                }
            }

            // Program favorite
            if let station = station {
                let isFavProg = store.isFavoriteProgram(title: program.title, stationId: station.id)
                Button {
                    store.toggleFavoriteProgram(program: program, station: station)
                } label: {
                    Label(
                        isFavProg ? "登録済み" : "お気に入り番組",
                        systemImage: isFavProg ? "bookmark.fill" : "bookmark"
                    )
                }
            }

            if isLoading {
                ProgressView().scaleEffect(0.7)
            }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note.list")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("番組を選択してください")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    // MARK: - Playback

    private func playProgram(_ program: Program) {
        isLoading = true
        errorMsg = nil

        Task {
            do {
                let urlStr: String
                if program.isPast {
                    guard let station = station else { return }
                    let urls = try await RadikoClient.shared.getTimefreePlaylistURLs(
                        stationId: station.id, ft: program.from, to: program.to)
                    urlStr = urls[0]
                } else {
                    guard let station = station else { return }
                    urlStr = try await RadikoClient.shared.getLiveStreamURL(stationId: station.id)
                }

                guard let url = URL(string: urlStr) else { return }
                let item = AVPlayerItem(url: url)
                player = AVPlayer(playerItem: item)
                player?.play()
                isPlaying = true
            } catch {
                errorMsg = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func stopPlayer() {
        player?.pause()
        player = nil
        isPlaying = false
    }
}
