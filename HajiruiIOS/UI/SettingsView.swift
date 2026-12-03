import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var key = ""
    @State private var model_ = ""
    @State private var sysVersion = ""
    @State private var controlPassword = ""

    private var currentVin: String? {
        if !model.session.vin.isEmpty { return model.session.vin }
        return model.vehicles.first?.vin
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("控制密钥 secretKey", text: $key)
                    TextField("伪装机型 x-Mobile-Model", text: $model_)
                    TextField("伪装系统版本 x-App-Sys-Version", text: $sysVersion)
                    HStack {
                        SecureField("控制密码 x-Rc-Pwd（6 位数字，可留空）", text: $controlPassword)
                            .keyboardType(.numberPad)
                        Button("校验") {
                            guard let vin = currentVin else {
                                model.toast = "先在车辆页选一台车"
                                return
                            }
                            Task { _ = await model.verifyPin(controlPassword, vin: vin) }
                        }
                        .disabled(controlPassword.count != 6 || model.busy)
                    }
                } header: {
                    Text("通道参数")
                } footer: {
                    Text("secretKey 与安卓端「设置 → 密钥」里的一致；控制密码走 /asd/v1/password/valid，RSA 加密后校验。")
                }

                Section {
                    Button("保存") {
                        model.session.secretKey = key
                        model.session.mobileModel = model_.isEmpty ? "iPhone" : model_
                        model.session.sysVersion = sysVersion.isEmpty ? "16" : sysVersion
                        model.session.controlPassword = controlPassword
                        model.session.save()
                        model.toast = "已保存"
                    }
                    if model.phase == .ready {
                        Button("退出登录", role: .destructive) { model.logout() }
                    }
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.0.3 (10003)")
                    LabeledContent("账号", value: model.session.phone.isEmpty ? "未登录" : model.session.phone)
                    LabeledContent("设备号", value: String(model.session.deviceId.prefix(8)) + "…")
                }
            }
            .navigationTitle("设置")
            .onAppear {
                key = model.session.secretKey
                model_ = model.session.mobileModel
                sysVersion = model.session.sysVersion
                controlPassword = model.session.controlPassword
            }
        }
    }
}
