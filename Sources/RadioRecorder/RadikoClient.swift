import Foundation

enum RadikoError: Error, LocalizedError {
    case authFailed(String)
    case networkError(String)
    case parseError(String)

    var errorDescription: String? {
        switch self {
        case .authFailed(let msg):   return "Auth failed: \(msg)"
        case .networkError(let msg): return "Network error: \(msg)"
        case .parseError(let msg):   return "Parse error: \(msg)"
        }
    }
}

actor RadikoClient {
    static let shared = RadikoClient()

    private let AUTH_KEY = "bcd151073c03b352e1ef2fd66c32209da9ca0afa"
    private let AUTH1_URL = "https://radiko.jp/v2/api/auth1"
    private let AUTH2_URL = "https://radiko.jp/v2/api/auth2"
    private let STATION_LIST_URL = "https://radiko.jp/v3/station/list/{area_id}.xml"
    private let PROGRAM_URL = "https://radiko.jp/v3/program/station/date/{date}/{station_id}.xml"
    private let STREAM_INFO_URL = "https://radiko.jp/v3/station/stream/aac_multi/{station_id}.xml"
    private let TIMEFREE_HOSTS = [
        "https://tf-f-rpaa-radiko.smartstream.ne.jp",
        "https://dr-wowza.radiko-cf.com",
    ]

    private(set) var authToken: String?
    private(set) var areaId: String?
    private(set) var isLoggedIn = false
    private(set) var hasTimefree30 = false
    private(set) var hasAreafree   = false

    private let LOGIN_URL       = "https://radiko.jp/ap/member/webapi/member/login"
    private let LOGIN_URL_V4    = "https://radiko.jp/v4/api/member/login"
    private let LOGOUT_URL      = "https://radiko.jp/v4/api/member/logout"

    private var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.httpCookieStorage = .shared
        cfg.httpShouldSetCookies = true
        return URLSession(configuration: cfg)
    }()

    // MARK: - Member login

    func login(mail: String, password: String) async throws {
        // ap/member/webapi エンドポイント（プラン情報も返す）を優先、失敗時は v4 にフォールバック
        do {
            try await loginWith(url: LOGIN_URL, mail: mail, password: password)
        } catch {
            try await loginWith(url: LOGIN_URL_V4, mail: mail, password: password)
        }
    }

    private func loginWith(url: String, mail: String, password: String) async throws {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("https://radiko.jp",  forHTTPHeaderField: "Origin")
        req.setValue("https://radiko.jp/", forHTTPHeaderField: "Referer")
        req.setValue("pc_html5",   forHTTPHeaderField: "X-Radiko-App")
        req.setValue("0.0.1",      forHTTPHeaderField: "X-Radiko-App-Version")
        req.setValue("dummy_user", forHTTPHeaderField: "X-Radiko-User")
        req.setValue("pc",         forHTTPHeaderField: "X-Radiko-Device")

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "mail", value: mail),
            URLQueryItem(name: "pass", value: password),
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        let (data, resp) = try await session.data(for: req)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            let msg: String
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let em = json["error_message"] as? String, !em.isEmpty {
                msg = em
            } else {
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                msg = "HTTP \(status): \(String(data: data, encoding: .utf8)?.prefix(300) ?? "")"
            }
            throw RadikoError.authFailed(msg)
        }

        isLoggedIn = true

        // ap エンドポイントはプラン情報 (privileges) を返す
        // privileges: ["1"] = areafree, ["2"] = timefree30
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let privs = json["privileges"] as? [String] {
            hasAreafree   = privs.contains("1")
            hasTimefree30 = privs.contains("2")
        }
    }

    func logout() async {
        var req = URLRequest(url: URL(string: LOGOUT_URL)!)
        req.httpMethod = "POST"
        _ = try? await session.data(for: req)
        isLoggedIn = false
        // Clear radiko cookies
        if let cookies = HTTPCookieStorage.shared.cookies {
            cookies.filter { $0.domain.contains("radiko.jp") }
                   .forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        }
    }

    /// radiko.jp ドメインの Cookie を "name=value; ..." 形式で返す（ffmpeg ヘッダー用）
    func cookieHeader() -> String? {
        guard let url = URL(string: "https://radiko.jp"),
              let cookies = HTTPCookieStorage.shared.cookies(for: url),
              !cookies.isEmpty
        else { return nil }
        return cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    // MARK: - Public API

    func authenticate() async throws {
        let commonHeaders: [String: String] = [
            "X-Radiko-App": "pc_html5",
            "X-Radiko-App-Version": "0.0.1",
            "X-Radiko-User": "dummy_user",
            "X-Radiko-Device": "pc",
        ]

        // auth1
        var req1 = URLRequest(url: URL(string: AUTH1_URL)!)
        commonHeaders.forEach { req1.setValue($1, forHTTPHeaderField: $0) }
        let (_, resp1) = try await session.data(for: req1)
        guard let h1 = resp1 as? HTTPURLResponse, h1.statusCode == 200 else {
            throw RadikoError.authFailed("auth1 status != 200")
        }

        guard
            let token = h1.value(forHTTPHeaderField: "X-Radiko-AuthToken"),
            let offsetStr = h1.value(forHTTPHeaderField: "X-Radiko-KeyOffset"),
            let lengthStr = h1.value(forHTTPHeaderField: "X-Radiko-KeyLength"),
            let offset = Int(offsetStr),
            let length = Int(lengthStr)
        else {
            throw RadikoError.authFailed("auth1 missing headers")
        }

        let keyBytes = Array(AUTH_KEY.utf8)
        let partial = String(bytes: keyBytes[offset..<(offset + length)], encoding: .utf8) ?? ""
        let partialKey = Data(partial.utf8).base64EncodedString()

        // auth2
        var req2 = URLRequest(url: URL(string: AUTH2_URL)!)
        commonHeaders.forEach { req2.setValue($1, forHTTPHeaderField: $0) }
        req2.setValue(token, forHTTPHeaderField: "X-Radiko-AuthToken")
        req2.setValue(partialKey, forHTTPHeaderField: "X-Radiko-PartialKey")

        let (data2, resp2) = try await session.data(for: req2)
        guard let h2 = resp2 as? HTTPURLResponse, h2.statusCode == 200 else {
            throw RadikoError.authFailed("auth2 status != 200")
        }

        let body = String(data: data2, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = body.split(separator: ",")
        authToken = token
        areaId = parts.first.map(String.init)
    }

    func getStations(areaId: String = "JP13") async throws -> [Station] {
        let urlStr = STATION_LIST_URL.replacingOccurrences(of: "{area_id}", with: areaId)
        let (data, resp) = try await session.data(from: URL(string: urlStr)!)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            throw RadikoError.networkError("station list fetch failed")
        }

        return try parseStations(data: data)
    }

    func getPrograms(stationId: String, date: Date = Date()) async throws -> [Program] {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd"
        df.timeZone = TimeZone(identifier: "Asia/Tokyo")
        let dateStr = df.string(from: date)

        let urlStr = PROGRAM_URL
            .replacingOccurrences(of: "{date}", with: dateStr)
            .replacingOccurrences(of: "{station_id}", with: stationId)
        let (data, resp) = try await session.data(from: URL(string: urlStr)!)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            throw RadikoError.networkError("program fetch failed")
        }

        return try parsePrograms(data: data)
    }

    func getLiveStreamURL(stationId: String) async throws -> String {
        if authToken == nil { try await authenticate() }

        let urlStr = STREAM_INFO_URL.replacingOccurrences(of: "{station_id}", with: stationId)
        var req = URLRequest(url: URL(string: urlStr)!)
        req.setValue(authToken, forHTTPHeaderField: "X-Radiko-AuthToken")

        let (data, resp) = try await session.data(for: req)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200 else {
            throw RadikoError.networkError("stream info fetch failed")
        }

        guard let xml = try? XMLDocument(data: data),
              let urlEl = try? xml.nodes(forXPath: ".//url").first,
              let m3u8 = urlEl.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !m3u8.isEmpty
        else {
            throw RadikoError.parseError("m3u8 url not found")
        }
        return m3u8
    }

    func getTimefreePlaylistURLs(stationId: String, ft: String, to: String, l: Int = 15) async throws -> [String] {
        if authToken == nil { try await authenticate() }

        let lsid = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var comps = URLComponents()
        comps.queryItems = [
            .init(name: "station_id", value: stationId),
            .init(name: "start_at",   value: ft),
            .init(name: "ft",         value: ft),
            .init(name: "end_at",     value: to),
            .init(name: "to",         value: to),
            .init(name: "seek",       value: ft),
            .init(name: "preroll",    value: "0"),
            .init(name: "l",          value: String(l)),
            .init(name: "lsid",       value: lsid),
            .init(name: "type",       value: "b"),
        ]
        let query = comps.url?.query ?? ""
        return TIMEFREE_HOSTS.map { "\($0)/tf/playlist.m3u8?\(query)" }
    }

    // MARK: - Parsing

    private func parseStations(data: Data) throws -> [Station] {
        guard let xml = try? XMLDocument(data: data) else {
            throw RadikoError.parseError("invalid XML for stations")
        }
        let nodes = (try? xml.nodes(forXPath: ".//station")) ?? []
        return nodes.compactMap { node -> Station? in
            guard let el = node as? XMLElement else { return nil }
            let id   = el.elements(forName: "id").first?.stringValue ?? ""
            let name = el.elements(forName: "name").first?.stringValue ?? ""
            let logo = el.elements(forName: "logo_large").first?.stringValue
                    ?? el.elements(forName: "logo").first?.stringValue
            guard !id.isEmpty else { return nil }
            return Station(id: id, name: name, logoURL: logo)
        }
    }

    private func parsePrograms(data: Data) throws -> [Program] {
        guard let xml = try? XMLDocument(data: data) else {
            throw RadikoError.parseError("invalid XML for programs")
        }
        let nodes = (try? xml.nodes(forXPath: ".//prog")) ?? []
        return nodes.compactMap { node -> Program? in
            guard let el = node as? XMLElement else { return nil }
            let id        = el.attribute(forName: "id")?.stringValue ?? UUID().uuidString
            let ft        = el.attribute(forName: "ft")?.stringValue ?? ""
            let to        = el.attribute(forName: "to")?.stringValue ?? ""
            let title     = el.elements(forName: "title").first?.stringValue ?? ""
            let performer = el.elements(forName: "pfm").first?.stringValue ?? ""
            let info      = el.elements(forName: "info").first?.stringValue ?? ""
            return Program(id: id, title: title, performer: performer, info: info, from: ft, to: to)
        }
    }
}
