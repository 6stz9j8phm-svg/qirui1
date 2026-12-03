import Foundation

/// 车控通道（对应 protocol/lion/LionClient + protocol/control/LionControlChannel）
/// 实测路径：POST https://app-lioncloud.mychery.com{path}
/// 头部签名：x-App-Id/x-App-Sys/x-App-Sys-Version/x-Mobile-Model/timestamp/nonce/sign/x-Rc-Pwd
struct LionClient {
    static let base = "https://app-lioncloud.mychery.com"

    var userId: String
    var sdkToken: String
    var secretKey: String
    var mobileModel: String
    var sysVersion: String
    var controlPassword: String

    /// 车控指令终态（对应 protocol/control/TerminalKind）
    enum Terminal: String {
        case ok          // 已执行
        case legacyOk    // 服务端说已执行，车况没更新
        case ambiguous   // 服务端没确认，也没有可回读字段
        case timeout     // 没回报结果
        case failed      // 车辆执行失败
        case rejected    // 车端拒绝
        case unknown     // 看不懂的回报
        case pending     // 还没结束
    }

    struct Receipt {
        var seq: String
        var terminal: Terminal
        var message: String
        var ok: Bool { terminal == .ok || terminal == .legacyOk }
    }

    /// 平台错误码语义（取自 LionControlChannel.rejected 的文案）
    static let codeMessages: [String: String] = [
        "A00082": "上一条指令还没结束",
        "A00083": "车辆不存在（VIN 或票不对）",
        "A00088": "这台车不在新通道上，车控还没接",
        "A00877": "签名被拒，密钥可能已轮换",
        "A08980": "本车没有这项权限",
        "A00079": "车辆执行失败"
    ]

    static func message(forCode code: String) -> String? {
        codeMessages[code]
    }

    struct Reply {
        var status: Int
        var code: String
        var message: String
        var body: Any?

        var ok: Bool { status == 200 && (code.isEmpty || code == "200" || code == "0" || code == "A00000") }
        var summary: String {
            if !message.isEmpty { return message }
            if !code.isEmpty { return "code=\(code)" }
            return status == 200 ? "已下发" : "HTTP \(status)"
        }
    }

    // MARK: - 请求

    private func headers(body: [String: Any]) -> [String: String] {
        let timestamp = String(Int(Date().timeIntervalSince1970 * 1000))
        let nonce = Sign.randomId(16)
        let sign = LionSign(secretKey: secretKey).sign(body: body, nonce: nonce, timestamp: timestamp)

        var h: [String: String] = [
            "userId": userId,
            "Authorization": sdkToken,
            "x-sermant-group": "",
            "x-App-Id": "chery",
            "x-App-Sys": "Android",
            "x-App-Sys-Version": sysVersion,
            "x-Mobile-Model": mobileModel,
            "timestamp": timestamp,
            "nonce": nonce,
            "sign": sign,
            "Content-Type": "application/json; charset=UTF8",
            "User-Agent": HTTP.userAgent
        ]
        if !controlPassword.isEmpty { h["x-Rc-Pwd"] = controlPassword }
        return h
    }

    func post(_ path: String, _ payload: [String: Any], timeout: TimeInterval = 25) async throws -> Reply {
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])
        let (status, data) = try await HTTP.send(Self.base + path,
                                                headers: headers(body: payload),
                                                body: body,
                                                timeout: timeout)
        var json: Any?
        if !data.isEmpty {
            json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        }
        let code = HTTP.pick(["code", "resultCode"], in: json) ?? ""
        let msg = HTTP.pick(["msg", "message", "resultMessage"], in: json) ?? ""
        let inner = (json as? [String: Any])?["body"]
        return Reply(status: status, code: code, message: msg, body: inner ?? json)
    }

    // MARK: - 车控

    /// 下发一条控制指令；body 里必带 vin
    func control(vin: String, path: String, fields: [String: Any]) async throws -> Reply {
        var payload = fields
        payload["vin"] = vin
        return try await post(path, payload)
    }

    /// 唤醒 T-Box（对应 /asc/v1/vc/wakeup）
    func wakeup(vin: String) async throws -> Reply {
        try await post("/asc/v1/vc/wakeup", ["vin": vin])
    }

    /// 车况快照（对应 /asd/v1/rt/data）
    func snapshot(vin: String) async throws -> Reply {
        try await post("/asd/v1/rt/data", ["vin": vin])
    }

    /// 权限列表（对应 /asd/v1/baseData/vehicle/permissions）
    func permissions(vin: String, roleTypes: [String] = []) async throws -> Reply {
        try await post("/asd/v1/baseData/vehicle/permissions",
                       ["vin": vin, "roleTypes": roleTypes])
    }

    // MARK: - 控制密码（对应 /asd/v1/password/*）

    /// 原包里内置的一把备选公钥（服务端不下发时用）
    static let fallbackPublicKeyPEM = """
    -----BEGIN PUBLIC KEY-----
    MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAzznbIroMgq4yJQjv2Nqi
    xQr0JJdWomJCUKYpe1x+AQPeH82z/7NSHqVQxtSuL/2mV9tKc/VYO6tbL0rlCFVI
    6mT43bPuF/hAWgQD1nhpsF3t9qWydO/DWQDBxo8tO+D4yYyIiarbMXhYczL0jTMR
    5srv/Nn/unr78uE4V4/S2OyELiofrNoO2VsNSJC3sO0xTRcZXG0vPoE7MT07Wq2o
    R+raVVSbfJHkQhZdM1i826Oe70WuqIrgMZnM+IkOy94kYL34c7/DRm7zmPfJxQ/z
    txT0MyvXfu7mNYbqb2dZIH0ChPVYNSgV732lZx6PugX0gkJqhY7pjjCYGExdfIcW
    kwIDAQAB
    -----END PUBLIC KEY-----
    """

    func passwordPublicKey(vin: String, tid: Int = 1) async throws -> String {
        let reply = try await post("/asd/v1/password/getPublicKey",
                                   ["vin": vin, "channelCode": "chery", "platform": "chery", "tid": tid])
        let pem = HTTP.pick(["publicKeyPem", "publicKey"], in: reply.body) ?? ""
        return pem.contains("BEGIN PUBLIC KEY") ? pem : Self.fallbackPublicKeyPEM
    }

    /// 查询这台车有没有设控制密码、还剩几次
    func passwordCheck(vin: String, tid: Int = 1) async throws -> Reply {
        try await post("/asd/v1/password/check",
                       ["vin": vin, "channelCode": "chery", "platform": "chery", "tid": tid])
    }

    /// 校验 6 位控制密码：RSA/PKCS1 加密后上传
    func passwordValid(vin: String, pin: String, tid: Int = 1) async throws -> Reply {
        guard RSA.isPinFormat(pin) else { throw HTTPError.decode("车控密码必须是 6 位数字") }
        let pem = try await passwordPublicKey(vin: vin, tid: tid)
        let encrypted = try RSA.encrypt(pin, publicKeyPEM: pem)
        return try await post("/asd/v1/password/valid",
                              ["vin": vin,
                               "tid": tid,
                               "channelCode": "chery",
                               "platform": 1,
                               "type": 1,
                               "encryptedPin": encrypted,
                               "password": encrypted])
    }

    // MARK: - 执行回执轮询（对应 observe / awaitTerminal / settle）

    /// 控制回包里取 seq：顶层或 body 里都认
    static func seq(from reply: Reply) -> String {
        HTTP.pick(["seq", "commandSeq"], in: reply.body) ?? ""
    }

    /// 单次查询结果：POST /asd/v1/vehicle/control/result {vin, seq}
    func result(vin: String, seq: String) async throws -> Reply {
        try await post("/asd/v1/vehicle/control/result", ["vin": vin, "seq": seq], timeout: 15)
    }

    /// 轮询到终态：默认 2 秒一次（原包 0x7d0），普通指令 30 秒、上报慢的 45 秒
    func awaitResult(vin: String,
                     seq: String,
                     timeout: TimeInterval = 30,
                     slow: Bool = false) async -> Receipt {
        let deadline = Date().addingTimeInterval(slow ? max(timeout, 45) : timeout)
        var lastRaw = ""

        while Date() < deadline {
            do {
                let reply = try await result(vin: vin, seq: seq)
                lastRaw = reply.summary

                if let friendly = Self.message(forCode: reply.code) {
                    let terminal: Terminal = reply.code == "A00079" ? .failed : .rejected
                    return Receipt(seq: seq, terminal: terminal,
                                   message: "\(friendly)（code=\(reply.code)）")
                }

                if let state = Self.terminalFromBody(reply.body) {
                    return Receipt(seq: seq, terminal: state,
                                   message: Self.describe(state, seq: seq, raw: lastRaw))
                }
            } catch {
                lastRaw = error.localizedDescription
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }

        return Receipt(seq: seq, terminal: .timeout,
                       message: Self.describe(.timeout, seq: seq, raw: lastRaw))
    }

    /// 车端回执字段判定（服务端把执行结果放在 body 的多层字段里，这里按已知写法逐个认）
    static func terminalFromBody(_ body: Any?) -> Terminal? {
        guard let body = body else { return nil }

        let pendingWords = ["processing", "pending", "running", "doing", "2"]
        let okWords = ["success", "ok", "finish", "finished", "done", "1"]
        let failWords = ["fail", "failed", "error", "3"]

        let candidateKeys = ["result", "status", "state", "execResult", "controlResult",
                             "executeResult", "resultCode", "cmdResult"]
        for key in candidateKeys {
            guard let raw = HTTP.pick([key], in: body)?.lowercased(), !raw.isEmpty else { continue }
            if pendingWords.contains(raw) { return .pending }
            if okWords.contains(raw) { return .ok }
            if failWords.contains(raw) { return .failed }
        }

        // body 里有明确的执行时间/回执文本但没状态字段 → 视为已执行
        if HTTP.pick(["execTime", "finishTime", "reportTime"], in: body) != nil { return .ok }
        return nil
    }

    static func describe(_ terminal: Terminal, seq: String, raw: String) -> String {
        switch terminal {
        case .ok: return "已执行"
        case .legacyOk: return "服务端说已执行，但车况没更新。请到车边确认。"
        case .ambiguous: return "服务端没确认动作，也没有可回读的车况字段。请到车边确认。"
        case .timeout: return "车辆没回报结果，指令可能已经执行。请到车边确认。"
        case .failed: return "车辆执行失败"
        case .rejected: return "车端拒绝了这条指令"
        case .unknown: return "车辆回报了看不懂的结果（\(raw)）。请到车边确认。"
        case .pending: return "还在等车端回执（seq=\(seq)）"
        }
    }

    /// 完整的下发流程：唤醒 → 下发 → 轮询回执（对应 LionControlChannel.execute）
    func execute(vin: String,
                 path: String,
                 fields: [String: Any],
                 slow: Bool = false,
                 timeout: TimeInterval = 30) async throws -> (Reply, Receipt?) {
        // 1) 唤醒 T-Box，失败不阻断（车可能已经在线）
        _ = try? await wakeup(vin: vin)

        // 2) 下发
        let reply = try await control(vin: vin, path: path, fields: fields)

        // 3) 平台层面直接拒绝就不用轮询了
        if let friendly = Self.message(forCode: reply.code) {
            let terminal: Terminal = reply.code == "A00079" ? .failed : .rejected
            return (reply, Receipt(seq: "", terminal: terminal,
                                   message: "\(friendly)（code=\(reply.code)）"))
        }

        // 4) 有 seq 才轮询
        let seq = Self.seq(from: reply)
        guard !seq.isEmpty else {
            return (reply, Receipt(seq: "", terminal: .ambiguous,
                                   message: Self.describe(.ambiguous, seq: "", raw: reply.summary)))
        }
        let receipt = await awaitResult(vin: vin, seq: seq, timeout: timeout, slow: slow)
        return (reply, receipt)
    }
}
