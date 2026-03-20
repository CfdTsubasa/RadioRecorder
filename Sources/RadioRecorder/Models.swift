import Foundation

struct Station: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let logoURL: String?
}

struct Program: Identifiable, Equatable {
    static func == (lhs: Program, rhs: Program) -> Bool { lhs.id == rhs.id }
    let id: String
    let title: String
    let performer: String
    let info: String
    let from: String  // "YYYYMMDDHHMMSS"
    let to: String    // "YYYYMMDDHHMMSS"

    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMddHHmmss"
        f.locale = Locale(identifier: "ja_JP")
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")
        return f
    }()

    var startDate: Date? { Self.fmt.date(from: from) }
    var endDate: Date?   { Self.fmt.date(from: to) }

    var isPast: Bool {
        guard let end = endDate else { return false }
        return end < Date()
    }
    var isFuture: Bool {
        guard let start = startDate else { return false }
        return start > Date()
    }
    var isLive: Bool { !isPast && !isFuture }

    var durationSeconds: Int {
        guard let s = startDate, let e = endDate else { return 0 }
        return max(0, Int(e.timeIntervalSince(s)))
    }

    var formattedTime: String {
        guard let s = startDate, let e = endDate else { return from }
        let tf = DateFormatter()
        tf.dateFormat = "HH:mm"
        tf.timeZone = TimeZone(identifier: "Asia/Tokyo")
        return "\(tf.string(from: s)) - \(tf.string(from: e))"
    }
}

struct FavoriteProgram: Identifiable, Codable {
    let id: UUID
    let stationId: String
    let stationName: String
    let programTitle: String
    var weekday: Int      // Calendar.weekday: 1=日, 2=月, ..., 7=土; 0=不明
    var startTime: String // "HH:mm" or ""

    init(stationId: String, stationName: String, programTitle: String,
         weekday: Int = 0, startTime: String = "") {
        self.id = UUID()
        self.stationId = stationId
        self.stationName = stationName
        self.programTitle = programTitle
        self.weekday = weekday
        self.startTime = startTime
    }

    // 旧データ (weekday/startTime なし) との後方互換
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id        = try c.decode(UUID.self,   forKey: .id)
        stationId = try c.decode(String.self, forKey: .stationId)
        stationName  = try c.decode(String.self, forKey: .stationName)
        programTitle = try c.decode(String.self, forKey: .programTitle)
        weekday   = (try? c.decode(Int.self,    forKey: .weekday))    ?? 0
        startTime = (try? c.decode(String.self, forKey: .startTime))  ?? ""
    }
}

struct RecordingJob: Identifiable {
    let id: UUID
    let stationId: String
    let stationName: String
    let programTitle: String
    let programFrom: String   // "YYYYMMDDHHMMSS"
    let programTo: String     // "YYYYMMDDHHMMSS"
    let outputPath: String
    var status: JobStatus

    // Progress tracking
    var progress: Double = 0.0
    var elapsedSeconds: Int = 0
    var totalSeconds: Int = 0
    var speedX: Double = 0.0

    enum JobStatus {
        case running, completed, failed(String)
    }

    init(stationId: String, stationName: String, programTitle: String,
         programFrom: String, programTo: String, outputPath: String, totalSeconds: Int = 0) {
        self.id = UUID()
        self.stationId = stationId
        self.stationName = stationName
        self.programTitle = programTitle
        self.programFrom = programFrom
        self.programTo = programTo
        self.outputPath = outputPath
        self.totalSeconds = totalSeconds
        self.status = .running
    }

    /// "03/20 10:00〜11:00" 形式
    var formattedBroadcastTime: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMddHHmmss"
        fmt.timeZone = TimeZone(identifier: "Asia/Tokyo")
        let tf = DateFormatter()
        tf.timeZone = TimeZone(identifier: "Asia/Tokyo")

        guard let s = fmt.date(from: programFrom), let e = fmt.date(from: programTo) else {
            return ""
        }
        tf.dateFormat = "M/d HH:mm"
        let start = tf.string(from: s)
        tf.dateFormat = "HH:mm"
        let end = tf.string(from: e)
        return "\(start)〜\(end)"
    }
}
