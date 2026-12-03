import Foundation

enum HTTPError: LocalizedError {
    case badURL
    case transport(String)
    case http(Int, String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址无效"
        case .transport(let m): return "网络失败：\(m)"
        case .http(let c, let m): return "HTTP \(c)：\(m)"
        case .decode(let m): return "解析失败：\(m)"
        }
    }
}

struct HTTP {
    static let userAgent = "okhttp/5.2.1"

    @discardableResult
    static func send(_ url: String,
                     method: String = "POST",
                     headers: [String: String] = [:],
                     body: Data? = nil,
                     timeout: TimeInterval = 20) async throws -> (Int, Data) {
        guard let u = URL(string: url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (status, data)
        } catch {
            throw HTTPError.transport(error.localizedDescription)
        }
    }

    static func sendJSON(_ url: String,
                         method: String = "POST",
                         headers: [String: String] = [:],
                         json: [String: Any]? = nil,
                         timeout: TimeInterval = 20) async throws -> (Int, Any?) {
        var body: Data?
        if let json = json {
            body = try? JSONSerialization.data(withJSONObject: json, options: [])
        }
        let (status, data) = try await send(url, method: method, headers: headers, body: body, timeout: timeout)
        var parsed: Any?
        if !data.isEmpty {
            parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        }
        return (status, parsed)
    }

    /// 宽松取值：在任意层级的 JSON 里按 key 找第一个非空值（不同接口字段名不一致时兜底）
    static func pick(_ keys: [String], in any: Any?) -> String? {
        guard let any = any else { return nil }
        if let dict = any as? [String: Any] {
            for key in keys {
                if let v = dict[key], !(v is NSNull) {
                    if let s = v as? String, !s.isEmpty { return s }
                    if let n = v as? NSNumber { return n.stringValue }
                }
            }
            for (_, v) in dict {
                if let found = pick(keys, in: v) { return found }
            }
        }
        if let arr = any as? [Any] {
            for v in arr {
                if let found = pick(keys, in: v) { return found }
            }
        }
        return nil
    }

    static func dicts(_ any: Any?) -> [[String: Any]] {
        if let arr = any as? [[String: Any]] { return arr }
        if let dict = any as? [String: Any] {
            for key in ["data", "list", "records", "rows", "body"] {
                if let arr = dict[key] as? [[String: Any]] { return arr }
            }
            if let data = dict["data"] as? [String: Any] { return dicts(data) }
        }
        return []
    }
}
