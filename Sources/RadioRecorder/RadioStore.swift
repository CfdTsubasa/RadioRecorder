import Foundation
import Combine

@MainActor
class RadioStore: ObservableObject {
    static let shared = RadioStore()

    @Published var stations: [Station] = []
    @Published var selectedStation: Station?
    @Published var programs: [Program] = []
    @Published var selectedProgram: Program?
    @Published var selectedDate: Date = Date()
    @Published var favorites: [Station] = []
    @Published var favoritePrograms: [FavoriteProgram] = []
    @Published var recordingJobs: [RecordingJob] = []
    @Published var isLoadingStations = false
    @Published var isLoadingPrograms = false
    @Published var errorMessage: String?

    // MARK: - Login state
    enum LoginStatus: Equatable {
        case loggedOut, loading, loggedIn(String), failed(String)
    }
    @Published var loginStatus: LoginStatus = .loggedOut
    @Published var hasTimefree30 = false
    @Published var hasAreafree   = false

    var recordingFolder: String {
        get {
            UserDefaults.standard.string(forKey: "recordingFolder")
                ?? (FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                    .appendingPathComponent("RadioRecordings").path
                    ?? NSHomeDirectory() + "/RadioRecordings")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "recordingFolder")
            objectWillChange.send()
        }
    }

    /// Timefree parallel download chunk count (1 = sequential, 2 or 4 = parallel)
    var downloadConcurrency: Int {
        get { UserDefaults.standard.integer(forKey: "downloadConcurrency").nonZero ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: "downloadConcurrency"); objectWillChange.send() }
    }

    private let client = RadikoClient.shared
    private let favoritesKey = "favoriteStationIds"
    private let favoriteProgramsKey = "favoritePrograms"

    init() {
        loadFavorites()
        loadFavoritePrograms()
        loginIfSavedCredentials()
    }

    // MARK: - Login

    func login(mail: String, password: String) {
        loginStatus = .loading
        Task {
            do {
                try await client.login(mail: mail, password: password)
                UserDefaults.standard.set(mail, forKey: "radikoMail")
                KeychainHelper.save(password, key: "radikoPassword")
                hasTimefree30 = await client.hasTimefree30
                hasAreafree   = await client.hasAreafree
                loginStatus = .loggedIn(mail)
            } catch {
                loginStatus = .failed(error.localizedDescription)
            }
        }
    }

    func logout() {
        Task {
            await client.logout()
            UserDefaults.standard.removeObject(forKey: "radikoMail")
            KeychainHelper.delete(key: "radikoPassword")
            loginStatus = .loggedOut
        }
    }

    private func loginIfSavedCredentials() {
        let mail = UserDefaults.standard.string(forKey: "radikoMail") ?? ""
        let password = KeychainHelper.load(key: "radikoPassword") ?? ""
        guard !mail.isEmpty, !password.isEmpty else { return }
        login(mail: mail, password: password)
    }

    // MARK: - Load stations

    func loadStations() {
        guard !isLoadingStations else { return }
        isLoadingStations = true
        errorMessage = nil
        Task {
            do {
                let list = try await client.getStations()
                stations = list
                if selectedStation == nil, let first = list.first {
                    selectedStation = first
                    await loadPrograms(for: first)
                }
            } catch { errorMessage = error.localizedDescription }
            isLoadingStations = false
        }
    }

    func loadPrograms(for station: Station? = nil, date: Date? = nil) async {
        guard let station = station ?? selectedStation else { return }
        isLoadingPrograms = true
        errorMessage = nil
        do {
            programs = try await client.getPrograms(stationId: station.id, date: date ?? selectedDate)
        } catch { errorMessage = error.localizedDescription }
        isLoadingPrograms = false
    }

    func selectStation(_ station: Station) {
        selectedStation = station
        selectedProgram = nil
        Task { await loadPrograms(for: station) }
    }

    func selectDate(_ date: Date) {
        selectedDate = date
        Task { await loadPrograms(date: date) }
    }

    // MARK: - Recording

    func startRecording(program: Program) {
        guard let station = selectedStation else { return }

        let filename = makeFilename(station: station, program: program)
        let subfolder = makeProgramFolder(program: program)
        let outputPath = URL(fileURLWithPath: recordingFolder)
            .appendingPathComponent(subfolder)
            .appendingPathComponent(filename)
            .path
        let job = RecordingJob(
            stationId: station.id,
            stationName: station.name,
            programTitle: program.title,
            programFrom: program.from,
            programTo: program.to,
            outputPath: outputPath,
            totalSeconds: program.durationSeconds
        )
        recordingJobs.append(job)
        let jobId = job.id

        let progressHandler: @MainActor (Double, Int, Double) -> Void = { [weak self] progress, elapsed, speed in
            self?.updateJobProgress(jobId: jobId, progress: progress, elapsed: elapsed, speed: speed)
        }
        let completionHandler: @MainActor (Result<Void, Error>) -> Void = { [weak self] result in
            self?.handleJobCompletion(jobId: jobId, result: result)
        }

        Task {
            do {
                let token = await getOrFetchToken()
                let cookie = await client.cookieHeader()

                if program.isPast {
                    let concurrency = downloadConcurrency
                    let ranges = splitTimeRange(ft: program.from, to: program.to, n: concurrency)
                    let tmpDir = NSTemporaryDirectory()

                    var chunks: [RecordingChunk] = []
                    for (i, range) in ranges.enumerated() {
                        let urls = try await client.getTimefreePlaylistURLs(
                            stationId: station.id, ft: range.ft, to: range.to)
                        let path = ranges.count > 1
                            ? tmpDir + "chunk_\(jobId.uuidString)_\(i).aac"
                            : outputPath
                        chunks.append(RecordingChunk(playlistURLs: urls, outputPath: path, totalSeconds: range.seconds))
                    }

                    RecorderService.shared.recordTimefree(
                        job: job,
                        chunks: chunks,
                        authToken: token,
                        cookie: cookie,
                        onProgress: progressHandler,
                        completion: completionHandler
                    )
                } else {
                    let streamURL = try await client.getLiveStreamURL(stationId: station.id)
                    let duration = program.endDate.map { Int($0.timeIntervalSinceNow) }.map { max($0, 60) } ?? 3600
                    RecorderService.shared.recordLive(
                        job: job,
                        streamURL: streamURL,
                        durationSec: duration,
                        authToken: token,
                        cookie: cookie,
                        onProgress: progressHandler,
                        completion: completionHandler
                    )
                }
            } catch {
                updateJobStatus(jobId: jobId, status: .failed(error.localizedDescription))
            }
        }
    }

    func cancelRecording(jobId: UUID) {
        RecorderService.shared.cancel(jobId: jobId)
        recordingJobs.removeAll { $0.id == jobId }
    }

    // MARK: - Favorites

    func toggleFavorite(_ station: Station) {
        if favorites.contains(where: { $0.id == station.id }) {
            favorites.removeAll { $0.id == station.id }
        } else {
            favorites.append(station)
        }
        saveFavorites()
    }

    func isFavorite(_ station: Station) -> Bool {
        favorites.contains(where: { $0.id == station.id })
    }

    // MARK: - Favorite Programs

    func toggleFavoriteProgram(program: Program, station: Station) {
        if isFavoriteProgram(title: program.title, stationId: station.id) {
            favoritePrograms.removeAll { $0.programTitle == program.title && $0.stationId == station.id }
        } else {
            var weekday = 0
            var startTime = ""
            if let date = program.startDate {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
                weekday = cal.component(.weekday, from: date)
                let tf = DateFormatter()
                tf.dateFormat = "HH:mm"
                tf.timeZone = TimeZone(identifier: "Asia/Tokyo")
                startTime = tf.string(from: date)
            }
            favoritePrograms.append(FavoriteProgram(
                stationId: station.id, stationName: station.name,
                programTitle: program.title, weekday: weekday, startTime: startTime))
        }
        saveFavoritePrograms()
    }

    func isFavoriteProgram(title: String, stationId: String) -> Bool {
        favoritePrograms.contains { $0.programTitle == title && $0.stationId == stationId }
    }

    // MARK: - Private helpers

    private func getOrFetchToken() async -> String {
        if let t = await client.authToken { return t }
        try? await client.authenticate()
        return await client.authToken ?? ""
    }

    private func handleJobCompletion(jobId: UUID, result: Result<Void, Error>) {
        switch result {
        case .success:             updateJobStatus(jobId: jobId, status: .completed)
        case .failure(let e):      updateJobStatus(jobId: jobId, status: .failed(e.localizedDescription))
        }
    }

    private func updateJobStatus(jobId: UUID, status: RecordingJob.JobStatus) {
        guard let idx = recordingJobs.firstIndex(where: { $0.id == jobId }) else { return }
        recordingJobs[idx].status = status
    }

    private func updateJobProgress(jobId: UUID, progress: Double, elapsed: Int, speed: Double) {
        guard let idx = recordingJobs.firstIndex(where: { $0.id == jobId }) else { return }
        recordingJobs[idx].progress = progress
        recordingJobs[idx].elapsedSeconds = elapsed
        recordingJobs[idx].speedX = speed
    }

    private func makeFilename(station: Station, program: Program) -> String {
        let safe = program.title
            .components(separatedBy: .init(charactersIn: "/\\:*?\"<>|")).joined(separator: "-")
        return "\(station.id)_\(program.from)_\(safe).m4a"
    }

    /// 番組フォルダ名を生成する
    /// ルール1: " Hour.X" サフィックスを除去（Hour違いは同じ番組扱い）
    /// ルール2: "シン・ラジオ" で始まる番組は放送曜日を末尾に付加（曜日ごとに別番組扱い）
    private func makeProgramFolder(program: Program) -> String {
        var folderTitle = program.title

        // ルール1: " Hour.X" を除去
        if let range = folderTitle.range(of: #"\s+Hour\.\d+$"#, options: .regularExpression) {
            folderTitle = String(folderTitle[..<range.lowerBound])
        }

        // ルール2: シン・ラジオ → 曜日を付加
        if folderTitle.hasPrefix("シン・ラジオ"), let startDate = program.startDate {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            let weekday = cal.component(.weekday, from: startDate)
            let weekdayNames = ["", "日", "月", "火", "水", "木", "金", "土"]
            if weekday < weekdayNames.count {
                folderTitle += " \(weekdayNames[weekday])曜"
            }
        }

        return folderTitle
            .components(separatedBy: .init(charactersIn: "/\\:*?\"<>|")).joined(separator: "-")
    }

    // MARK: - Time range splitting for parallel download

    private func splitTimeRange(ft: String, to: String, n: Int) -> [(ft: String, to: String, seconds: Int)] {
        guard n > 1 else {
            return [(ft: ft, to: to, seconds: radikoSecondsInterval(ft: ft, to: to))]
        }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMddHHmmss"
        fmt.timeZone = TimeZone(identifier: "Asia/Tokyo")

        guard let start = fmt.date(from: ft), let end = fmt.date(from: to) else {
            return [(ft: ft, to: to, seconds: radikoSecondsInterval(ft: ft, to: to))]
        }

        let total = end.timeIntervalSince(start)
        let chunk = total / Double(n)

        return (0..<n).map { i in
            let s = start.addingTimeInterval(chunk * Double(i))
            let e = i == n - 1 ? end : start.addingTimeInterval(chunk * Double(i + 1))
            return (ft: fmt.string(from: s), to: fmt.string(from: e), seconds: Int(e.timeIntervalSince(s)))
        }
    }

    private func radikoSecondsInterval(ft: String, to: String) -> Int {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMddHHmmss"
        fmt.timeZone = TimeZone(identifier: "Asia/Tokyo")
        guard let s = fmt.date(from: ft), let e = fmt.date(from: to) else { return 0 }
        return max(0, Int(e.timeIntervalSince(s)))
    }

    // MARK: - Favorite programs persistence

    private func loadFavoritePrograms() {
        guard let data = UserDefaults.standard.data(forKey: favoriteProgramsKey),
              let decoded = try? JSONDecoder().decode([FavoriteProgram].self, from: data)
        else { return }
        favoritePrograms = decoded
    }

    func saveFavoriteProgramsPublic() {
        if let data = try? JSONEncoder().encode(favoritePrograms) {
            UserDefaults.standard.set(data, forKey: favoriteProgramsKey)
        }
    }

    private func saveFavoritePrograms() {
        saveFavoriteProgramsPublic()
    }

    // MARK: - Favorites persistence

    private func loadFavorites() {
        guard let ids = UserDefaults.standard.stringArray(forKey: favoritesKey) else { return }
        Task {
            while stations.isEmpty { try? await Task.sleep(nanoseconds: 300_000_000) }
            favorites = stations.filter { ids.contains($0.id) }
        }
    }

    private func saveFavorites() {
        UserDefaults.standard.set(favorites.map(\.id), forKey: favoritesKey)
    }
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
