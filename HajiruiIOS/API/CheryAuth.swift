import Foundation

/// 奇瑞 UAA 账号体系（对应 protocol/auth/AuthApi）
struct CheryAuth {
    static let uaa = "https://uaa2c.chery.cn"
    static let carService = "https://mobile-consumer-sapp.chery.cn/web/chery/car-service"

    struct Vehicle: Identifiable, Hashable {
        var id: String { vin }
        var vin: String
        var name: String
        var model: String
        var plate: String
        var imageUrl: String
    }

    struct TspSession {
        var userId: String
        var sdkToken: String
        var appSecret: String
        var expireAt: TimeInterval
    }

    // MARK: - 登录（短信验证码）

    /// 从登录/刷新响应里取令牌（服务端字段大小写不一致，宽松取）
    private static func tokens(_ json: Any?, _ prefix: String) throws -> (String, String) {
        let access = HTTP.pick(["access_token", "accessToken", "token"], in: json) ?? ""
        let refresh = HTTP.pick(["refresh_token", "refreshToken"], in: json) ?? ""
        guard !access.isEmpty else { throw HTTPError.decode("\(prefix)：响应里没有 access_token") }
        return (access, refresh)
    }

    static func sendSms(phone: String) async throws {
        let (status, json) = try await HTTP.sendJSON("\(uaa)/api/v1/common/mobile/sms",
                                                     json: ["mobile": phone, "template": "login"])
        try check(status, json, "发送验证码失败")
    }

    /// 返回 (accessToken, refreshToken)
    static func loginWithSms(phone: String, code: String) async throws -> (String, String) {
        let (status, json) = try await HTTP.sendJSON("\(uaa)/api/v1/uaa/mobile/mobile-code-login",
                                                     json: ["mobile": phone, "verificationCode": code])
        try check(status, json, "登录失败")
        return try tokens(json, "短信登录")
    }

    // MARK: - 登录（账号密码，AES 加密）

    /// 取一次性 AES 参数：POST /api/v1/common/secret {"algorithm":"aes","username":<手机号>}
    /// 响应里的 random 当 AES key、iv 当 IV，明文格式是 "<password>|<random>"
    static func loginWithPassword(phone: String, password: String) async throws -> (String, String) {
        let (sStatus, sJson) = try await HTTP.sendJSON("\(uaa)/api/v1/common/secret",
                                                       json: ["algorithm": "aes", "username": phone])
        try check(sStatus, sJson, "获取登录密钥失败")
        let random = HTTP.pick(["random"], in: sJson) ?? ""
        let iv = HTTP.pick(["iv"], in: sJson) ?? ""
        guard !random.isEmpty, !iv.isEmpty else { throw HTTPError.decode("密钥响应缺少 random / iv") }

        let encrypted = try AESCrypt.encrypt(password: password, random: random, iv: iv)
        let (status, json) = try await HTTP.sendJSON("\(uaa)/api/v1/uaa/mobile/token/secret/app",
                                                     json: ["username": phone,
                                                            "password": encrypted,
                                                            "client_id": "bigapp"])
        try check(status, json, "密码登录失败")
        return try tokens(json, "密码登录")
    }

    static func refresh(refreshToken: String) async throws -> (String, String) {
        let (status, json) = try await HTTP.sendJSON("\(uaa)/api/v1/uaa/oauth/refresh-token",
                                                     json: ["grant_type": "refresh_token",
                                                            "refresh_token": refreshToken])
        try check(status, json, "刷新令牌失败")
        let (access, newRefresh) = try tokens(json, "刷新令牌")
        return (access, newRefresh.isEmpty ? refreshToken : newRefresh)
    }

    // MARK: - 车辆

    static func listVehicles(accessToken: String) async throws -> [Vehicle] {
        let (status, json) = try await HTTP.sendJSON("\(carService)/v2/car-manage/list",
                                                     headers: auth(accessToken),
                                                     json: [:])
        try check(status, json, "拉取车辆列表失败")
        return HTTP.dicts(json).compactMap { row in
            let vin = HTTP.pick(["vin", "VIN"], in: row) ?? ""
            guard !vin.isEmpty else { return nil }
            return Vehicle(vin: vin,
                           name: HTTP.pick(["vehicleName", "nickName", "carName", "name"], in: row) ?? "我的车",
                           model: HTTP.pick(["modelName", "seriesName", "model"], in: row) ?? "",
                           plate: HTTP.pick(["plateNumber", "plateNo", "licensePlate"], in: row) ?? "",
                           imageUrl: HTTP.pick(["imageUrl", "coverImage", "imgUrl"], in: row) ?? "")
        }
    }

    /// 换取 Lion 通道用的 TSP 票（对应 getTspSdkToken）
    static func tspSession(accessToken: String, vin: String) async throws -> TspSession {
        let (status, json) = try await HTTP.sendJSON("\(carService)/v2/car-appsdk/getTspSdkToken",
                                                     headers: auth(accessToken),
                                                     json: ["vin": vin])
        try check(status, json, "换取 TSP 票失败")
        let sdkToken = HTTP.pick(["sdkToken", "token"], in: json) ?? ""
        let userId = HTTP.pick(["userId", "stspUserId", "dtspUserId"], in: json) ?? ""
        guard !sdkToken.isEmpty else { throw HTTPError.decode("响应里没有 sdkToken") }
        return TspSession(userId: userId,
                          sdkToken: sdkToken,
                          appSecret: HTTP.pick(["appSecret"], in: json) ?? "",
                          expireAt: Date().addingTimeInterval(1800))
    }

    // MARK: - 工具

    static func auth(_ token: String) -> [String: String] {
        ["Authorization": token.hasPrefix("Bearer") ? token : "Bearer \(token)"]
    }

    static func check(_ status: Int, _ json: Any?, _ prefix: String) throws {
        guard (200..<300).contains(status) else {
            let msg = HTTP.pick(["message", "msg", "error"], in: json) ?? "\(status)"
            throw HTTPError.http(status, "\(prefix)：\(msg)")
        }
    }
}
