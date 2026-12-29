import Foundation

struct ApiClient {
    var baseURL: String
    var apiKey: String = ""
    var session: String = ""

    private func request<T: Decodable>(_ method: String, _ path: String,
                                       body: [String: Any]? = nil,
                                       as type: T.Type,
                                       timeout: TimeInterval = 35) async throws -> T {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-API-Key") }
        if !session.isEmpty { req.setValue("omnirat_session=" + session, forHTTPHeaderField: "Cookie") }
        if let body = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if !(200..<300).contains(http.statusCode) {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let msg = (json?["error"] as? String) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "OmniRAT", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    /// 账号密码登录: POST /api/v1/login, 从 Set-Cookie 取出 omnirat_session。
    static func login(baseURL: String, username: String, password: String) async throws -> (user: String, token: String) {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/api/v1/login") else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["username": username, "password": password])
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if !(200..<300).contains(http.statusCode) {
            let msg = (json?["error"] as? String) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "OmniRAT", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        var token = ""
        let setCookie = http.value(forHTTPHeaderField: "Set-Cookie") ?? ""
        for part in setCookie.components(separatedBy: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")
            if kv.count >= 2 && kv[0] == "omnirat_session" {
                token = kv.dropFirst().joined(separator: "=")
            }
        }
        if token.isEmpty, let cookies = HTTPCookieStorage.shared.cookies(for: url) {
            for c in cookies where c.name == "omnirat_session" { token = c.value }
        }
        if token.isEmpty {
            throw NSError(domain: "OmniRAT", code: 500,
                          userInfo: [NSLocalizedDescriptionKey: "服务端未返回会话 Cookie"])
        }
        let user = (json?["user"] as? String) ?? username
        return (user, token)
    }

    struct OkResponse: Decodable { let ok: Bool? }

    func logout() async throws {
        _ = try await request("POST", "/api/v1/logout", as: OkResponse.self)
    }

    func devices() async throws -> [Device] {
        let res = try await request("GET", "/api/v1/devices", as: DevicesResponse.self)
        return res.devices
    }

    func exec(deviceId: String, op: String, args: [String: Any] = [:]) async throws -> CommandResult {
        let body: [String: Any] = ["op": op, "args": args]
        let res = try await request("POST", "/api/v1/devices/\(deviceId)/exec?wait=25",
                                    body: body, as: ExecResponse.self)
        return res.command
    }

    func fire(platform: String) async throws -> Campaign {
        try await request("POST", "/api/v1/zeroclick/fire",
                          body: ["platform": platform], as: Campaign.self)
    }

    func campaigns() async throws -> [Campaign] {
        let res = try await request("GET", "/api/v1/zeroclick/campaigns", as: CampaignsResponse.self)
        return res.campaigns
    }

    func targets() async throws -> [Target] {
        let res = try await request("GET", "/api/v1/zeroclick/targets", as: TargetsResponse.self)
        return res.targets
    }
}
