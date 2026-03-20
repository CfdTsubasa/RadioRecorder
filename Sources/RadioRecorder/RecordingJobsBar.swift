import SwiftUI

struct RecordingJobsBar: View {
    @EnvironmentObject var store: RadioStore

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                Text("録音")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 10)
                    .frame(width: 40)

                Divider().frame(height: 60)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.recordingJobs) { job in
                            JobCard(job: job)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
            .frame(height: 72)
            .background(.bar)
        }
    }
}

private struct JobCard: View {
    @EnvironmentObject var store: RadioStore
    let job: RecordingJob

    var body: some View {
        HStack(spacing: 8) {
            statusIcon

            VStack(alignment: .leading, spacing: 3) {
                // Station + title
                HStack(spacing: 4) {
                    Text(job.stationName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(job.programTitle)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                }

                // Broadcast datetime
                if !job.formattedBroadcastTime.isEmpty {
                    Text(job.formattedBroadcastTime)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                // Progress bar + numbers
                switch job.status {
                case .running:
                    ProgressView(value: job.progress)
                        .frame(width: 180)
                    HStack(spacing: 6) {
                        Text("\(formatSec(job.elapsedSeconds)) / \(formatSec(job.totalSeconds))")
                            .monospacedDigit()
                        if job.speedX > 0 {
                            Text(String(format: "%.1fx", job.speedX))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption2)

                case .completed:
                    Text("完了")
                        .font(.caption2)
                        .foregroundStyle(.green)

                case .failed(let msg):
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
            }
            .frame(width: 220, alignment: .leading)

            Button {
                store.cancelRecording(jobId: job.id)
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch job.status {
        case .running:
            ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
        case .completed:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
    }

    private func formatSec(_ s: Int) -> String {
        guard s > 0 else { return "0:00" }
        let h = s / 3600; let m = (s % 3600) / 60; let sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
