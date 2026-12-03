import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    @State private var mode = 0          // 0 = 验证码，1 = 密码
    @State private var phone = ""
    @State private var code = ""
    @State private var password = """"
    @State private var countdown = 0
    @State private var timer: Timer?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("登录方式", selection: $mode) {
                        Text("验证码").tag(0)
                        Text("密码").tag(1)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    TextField("手机号", text: $phone)
                        .keyboardType(.numberPad)
                        .textContentType(.telephoneNumber)
                    if mode == 0 {
                        HStack {
                            TextField("验证码", text: $code)
                                .keyboardType(.numberPad)
                            Button(countdown > 0 ? "\(countdown)s" : "获取验证码") {
                                Task {
                                    await model.sendSms(phone: phone)
                                    startCountdown()
                                }
                            }
                            .disabled(countdown > 0 || phone.isEmpty)
                        }
                    } else {
                        SecureField("登录密码", text: $password)
                    }
                } header: {
                    Text("奇瑞账号登录")
                } footer: {
                    Text("用车主本人手机号登录，与安卓端共用同一账号体系。")
                }

                Section {
                    Button {
                        Task {
                            if mode == 0 {
                                await model.login(phone: phone, code: code)
                            } else {
                                await model.loginWithPassword(phone: phone, password: password)
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if model.busy { ProgressView() } else { Text("登录").bold() }
                            Spacer()
                        }
                    }
                    .disabled(phone.isEmpty || model.busy
                              || (mode == 0 ? code.isEmpty : password.isEmpty))
                }
            }
            .navigationTitle("哈基瑞")
        }
    }

    private func startCountdown() {
        countdown = 60
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                if countdown > 0 { countdown -= 1 } else { timer?.invalidate() }
            }
        }
    }
}
