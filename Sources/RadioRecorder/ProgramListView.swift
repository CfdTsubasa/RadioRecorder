import SwiftUI

struct ProgramListView: View {
    @EnvironmentObject var store: RadioStore
    @State private var showDatePicker = false

    var body: some View {
        VStack(spacing: 0) {
            dateBar
            Divider()
            content
        }
        .navigationTitle(store.selectedStation?.name ?? "番組表")
    }

    @ViewBuilder
    private var content: some View {
        if store.isLoadingPrograms {
            ProgressView("読み込み中...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.programs.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .foregroundStyle(.secondary)
                Text("番組表を取得できませんでした")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(
                store.programs,
                selection: Binding(
                    get: { store.selectedProgram?.id },
                    set: { id in store.selectedProgram = store.programs.first { $0.id == id } }
                )
            ) { program in
                ProgramRowView(program: program)
                    .tag(program.id)
            }
            .listStyle(.inset)
        }
    }

    private var dateBar: some View {
        HStack {
            Button {
                store.selectDate(
                    Calendar.current.date(byAdding: .day, value: -1, to: store.selectedDate)
                    ?? store.selectedDate)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)

            Spacer()

            Button { showDatePicker.toggle() } label: {
                Text(formattedDate(store.selectedDate))
                    .font(.subheadline).fontWeight(.medium)
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showDatePicker) {
                DatePicker(
                    "",
                    selection: Binding(
                        get: { store.selectedDate },
                        set: { store.selectDate($0) }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .padding()
            }

            Spacer()

            Button {
                let next = Calendar.current.date(byAdding: .day, value: 1, to: store.selectedDate)
                    ?? store.selectedDate
                if next <= Date() { store.selectDate(next) }
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .disabled(!canGoForward)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var canGoForward: Bool {
        let next = Calendar.current.date(byAdding: .day, value: 1, to: store.selectedDate)
        return (next ?? .distantFuture) <= Date()
    }

    private func formattedDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "M月d日(E)"
        f.locale = Locale(identifier: "ja_JP")
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")
        return f.string(from: date)
    }
}

struct ProgramRowView: View {
    @EnvironmentObject var store: RadioStore
    let program: Program

    var body: some View {
        HStack(spacing: 8) {
            statusDot

            VStack(alignment: .leading, spacing: 2) {
                Text(program.formattedTime)
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                Text(program.title)
                    .font(.subheadline).lineLimit(1)
                if !program.performer.isEmpty {
                    Text(program.performer)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            Spacer()

            if !program.isFuture {
                Button {
                    store.selectedProgram = program
                    store.startRecording(program: program)
                } label: {
                    Image(systemName: "record.circle")
                }
                .buttonStyle(.borderless)
                .help("録音")
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusDot: some View {
        if program.isLive {
            Circle().fill(.red).frame(width: 7, height: 7)
        } else if program.isPast {
            Circle().fill(.blue.opacity(0.4)).frame(width: 7, height: 7)
        } else {
            Circle().stroke(.orange, lineWidth: 1.5).frame(width: 7, height: 7)
        }
    }
}
