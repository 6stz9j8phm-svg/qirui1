import SwiftUI

struct VehicleView: View {
    @EnvironmentObject private var model: AppModel
    let vehicle: CheryAuth.Vehicle

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(vehicle.name).font(.title3.bold())
                        Text(vehicle.vin).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.busy { ProgressView() }
                }
                NavigationLink {
                    SnapshotView(vehicle: vehicle)
                } label: {
                    Label("车况快照", systemImage: "speedometer")
                }
            }

            ForEach(ControlCatalog.categories) { cat in
                let items = ControlCatalog.controls(in: cat.key)
                if !items.isEmpty {
                    Section {
                        ForEach(items) { control in
                            NavigationLink {
                                ControlFormView(vehicle: vehicle, control: control)
                            } label: {
                                HStack {
                                    Image(systemName: ControlCatalog.symbol(cat.key))
                                        .frame(width: 22)
                                        .foregroundStyle(control.dangerous ? .red : .accentColor)
                                    Text(control.label)
                                    Spacer()
                                    if control.dangerous {
                                        Text("高风险").font(.caption2).foregroundStyle(.red)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(cat.label)
                    }
                }
            }

            Section("运行日志") {
                if model.lastLog.isEmpty {
                    Text("还没有下发记录").foregroundStyle(.secondary)
                } else {
                    ForEach(model.lastLog.prefix(20), id: \.self) { line in
                        Text(line).font(.caption.monospaced())
                    }
                }
            }
        }
        .navigationTitle(vehicle.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 单条指令的表单：按 control_catalog.json 的字段定义动态渲染
struct ControlFormView: View {
    @EnvironmentObject private var model: AppModel
    let vehicle: CheryAuth.Vehicle
    let control: ControlCatalog.Control

    @State private var values: [String: String] = [:]
    @State private var confirmDanger = false
    @State private var lastResult: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("接口", value: control.path).font(.caption)
            }

            Section("参数") {
                ForEach(control.fields) { field in
                    if !field.allowedValues.isEmpty {
                        Picker(field.name, selection: binding(field.name)) {
                            Text("未填").tag("")
                            ForEach(field.allowedValues, id: \.self) { v in
                                Text(v).tag(v)
                            }
                        }
                    } else {
                        HStack {
                            Text(field.name)
                            Spacer()
                            TextField(field.isNumber ? "数字" : "值",
                                      text: binding(field.name))
                                .multilineTextAlignment(.trailing)
                                .keyboardType(field.isNumber ? .numberPad : .default)
                                .autocorrectionDisabled()
                        }
                    }
                }
                if !control.constants.isEmpty {
                    ForEach(control.constants.keys.sorted(), id: \.self) { k in
                        LabeledContent(k, value: control.constants[k] ?? "").foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button(control.dangerous ? "确认下发（高风险）" : "下发指令") {
                    if control.dangerous { confirmDanger = true } else { send() }
                }
                .disabled(model.busy)
                if let lastResult = lastResult {
                    Text(lastResult).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(control.dangerous
                     ? "这条指令会直接动作车上的部件，确认车辆周边安全后再下发。"
                     : "下发后车端执行结果可能有延迟，可在车辆页看运行日志。")
            }
        }
        .navigationTitle(control.label)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: primeDefaults)
        .confirmationDialog("确认下发 \(control.label)？", isPresented: $confirmDanger, titleVisibility: .visible) {
            Button("确认下发", role: .destructive) { send() }
            Button("取消", role: .cancel) {}
        }
    }

    private func binding(_ name: String) -> Binding<String> {
        Binding(get: { values[name] ?? "" }, set: { values[name] = $0 })
    }

    private func primeDefaults() {
        // 不预填具体值：枚举参数必须由用户自己选，避免误下发
        for field in control.fields where values[field.name] == nil {
            values[field.name] = ""
        }
    }

    private func send() {
        var payload: [String: Any] = [:]
        for (k, v) in control.constants { payload[k] = v }
        for field in control.fields {
            guard let raw = values[field.name], !raw.isEmpty else { continue }
            payload[field.name] = field.isNumber ? (Int(raw) ?? raw) : raw
        }
        Task {
            let ok = await model.send(control, fields: payload, vin: vehicle.vin)
            lastResult = ok ? "已下发" : "下发失败，详见日志"
        }
    }
}
