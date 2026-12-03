import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case loggedOut
        case ready
    }

    @Published var phase: Phase = .loggedOut
    @Published var busy = false
    @Published var toast: String?
    @Published var vehicles: [CheryAuth.Vehicle] = []
    @Published var session: StoredSession
    @Published var lastLog: [String] = []
    @Published var snapshot: [SnapshotRow] = []

    private var tsp: CheryAuth.TspSession?

    init() {
        session = StoredSession.load()
        if session.deviceId.isEmpty {
            session.deviceId = Sign.randomId(32)
            session.save()
        }
        phase = session.accessToken.isEmpty ? .loggedOut : .ready
    }

    // MARK: - 登录

    func sendSms(phone: String) async {
        guard !phone.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await CheryAuth.sendSms(phone: phone)
            toast = "验证码已发送"
        } catch {
            toast = error.localizedDescription
        }
    }

    func login(phone: String, code: String) async {
        guard !phone.isEmpty, !code.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let (access, refresh) = try await CheryAuth.loginWithSms(phone: phone, code: code)
            session.phone = phone
            session.accessToken = access
            session.refreshToken = refresh
            session.save()
            phase = .ready
            await loadVehicles()
        } catch {
            toast = error.localizedDescription
        }
    }

    func logout() {
        session.accessToken = ""
        session.refreshToken = ""
        session.vin = ""
        session.save()
        vehicles = []
        tsp = nil
        phase = .loggedOut
    }

    func loginWithPassword(phone: String, password: String) async {
        guard !phone.isEmpty, !password.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let (access, refresh) = try await CheryAuth.loginWithPassword(phone: phone, password: password)
            session.phone = phone
            session.accessToken = access
            session.refreshToken = refresh
            session.save()
            phase = .ready
            await loadVehicles()
        } catch {
            toast = error.localizedDescription
        }
    }

    // MARK: - 车辆

    func loadVehicles() async {
        guard !session.accessToken.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            vehicles = try await CheryAuth.listVehicles(accessToken: session.accessToken)
            if session.vin.isEmpty, let first = vehicles.first { session.vin = first.vin; session.save() }
        } catch {
            toast = error.localizedDescription
        }
    }

    /// 打开某台车的控制通道：先用 UAA 票换 TSP 票
    func client(for vin: String) async throws -> LionClient {
        if tsp == nil || tsp!.expireAt < Date() {
            tsp = try await CheryAuth.tspSession(accessToken: session.accessToken, vin: vin)
        }
        guard let tsp = tsp else { throw HTTPError.decode("没有 TSP 票") }
        return LionClient(userId: tsp.userId,
                          sdkToken: tsp.sdkToken,
                          secretKey: session.secretKey,
                          mobileModel: session.mobileModel,
                          sysVersion: session.sysVersion,
                          controlPassword: session.controlPassword)
    }

    /// 车况上报慢的指令：等回执的时间放宽到 45 秒（原包 slowReporting 同口径）
    static let slowControls: Set<String> = [
        "cooling_control", "heating_control", "vehicle_standby",
        "pet_mode", "battery_pack_heat", "refrigerator_control"
    ]

    /// 下发控制指令
    func send(_ control: ControlCatalog.Control, fields: [String: Any], vin: String) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let c = try await client(for: vin)
            // 唤醒 → 下发 → 轮询 seq 回执
            let (reply, receipt) = try await c.execute(vin: vin,
                                                       path: control.path,
                                                       fields: fields,
                                                       slow: Self.slowControls.contains(control.key))
            if let receipt = receipt {
                log("\(control.label) → \(receipt.terminal.rawValue)：\(receipt.message)"
                    + (receipt.seq.isEmpty ? "" : " [seq=\(receipt.seq)]"))
                toast = "\(control.label)：\(receipt.message)"
                return receipt.ok
            }
            log("\(control.label) → \(reply.summary) [code=\(reply.code)]")
            toast = reply.ok ? "\(control.label)：\(reply.summary)" : "\(control.label) 失败：\(reply.summary)"
            return reply.ok
        } catch {
            log("\(control.label) ✗ \(error.localizedDescription)")
            toast = "\(control.label)：\(error.localizedDescription)"
            return false
        }
    }

    func snapshot(vin: String) async -> Any? {
        do {
            let c = try await client(for: vin)
            let reply = try await c.snapshot(vin: vin)
            log("车况 → \(reply.summary)")
            return reply.body
        } catch {
            toast = error.localizedDescription
            return nil
        }
    }

    // MARK: - 车况快照

    struct SnapshotRow: Identifiable {
        var id: String { label }
        var label: String
        var value: String
    }

    /// /asd/v1/rt/data 的字段 → 中文标签（字段名取自 lion/ConditionMapper）
    static let snapshotLabels: [(key: String, label: String, unit: String)] = [
        ("electricitySurplus", "电量", "%"),
        ("mileageSurplus", "续航", "km"),
        ("pureElectricRange", "纯电续航", "km"),
        ("oilSurplus", "油量", "%"),
        ("odometer", "总里程", "km"),
        ("batteryTemperature", "电池温度", "℃"),
        ("inCarTemperature", "车内温度", "℃"),
        ("lAreaTemp", "空调设定", "℃"),
        ("doorLock", "车门锁", ""),
        ("liftgateState", "尾门", ""),
        ("sunroofState", "天窗", ""),
        ("frontLeftWindowState", "左前窗", ""),
        ("frontRightWindowState", "右前窗", ""),
        ("backLeftWindowState", "左后窗", ""),
        ("backRightWindowState", "右后窗", ""),
        ("leftFrontTyrekPa", "左前胎压", "kPa"),
        ("rightFrontTyrekPa", "右前胎压", "kPa"),
        ("leftRearTyrekPa", "左后胎压", "kPa"),
        ("rightRearTyrekPa", "右后胎压", "kPa"),
        ("engineState", "发动机", ""),
        ("airState", "空调", ""),
        ("steeringWheelState", "方向盘加热", ""),
        ("sentinelMode", "哨兵模式", ""),
        ("acquisitionTime", "采集时间", ""),
        ("lat", "纬度", ""),
        ("lon", "经度", "")
    ]

    func loadSnapshot(vin: String) async {
        busy = true
        defer { busy = false }
        do {
            let c = try await client(for: vin)
            let reply = try await c.snapshot(vin: vin)
            log("车况 → \(reply.summary)")
            guard let body = reply.body else {
                toast = "车况没有回包"
                return
            }
            var rows: [SnapshotRow] = []
            for item in Self.snapshotLabels {
                if let raw = HTTP.pick([item.key], in: body), !raw.isEmpty {
                    let value = item.unit.isEmpty ? raw : "\(raw) \(item.unit)"
                    rows.append(SnapshotRow(label: item.label, value: value))
                }
            }
            snapshot = rows
            if rows.isEmpty { toast = "车况回包里没有识别到已知字段" }
        } catch {
            toast = error.localizedDescription
        }
    }

    // MARK: - 控制密码

    func verifyPin(_ pin: String, vin: String) async -> Bool {
        busy = true
        defer { busy = false }
        do {
            let c = try await client(for: vin)
            let reply = try await c.passwordValid(vin: vin, pin: pin)
            log("控制密码校验 → \(reply.summary) [code=\(reply.code)]")
            toast = reply.ok ? "控制密码正确" : "控制密码校验失败：\(reply.summary)"
            return reply.ok
        } catch {
            toast = error.localizedDescription
            return false
        }
    }

    func log(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        lastLog.insert("[\(f.string(from: Date()))] \(line)", at: 0)
        if lastLog.count > 100 { lastLog.removeLast() }
    }
}
