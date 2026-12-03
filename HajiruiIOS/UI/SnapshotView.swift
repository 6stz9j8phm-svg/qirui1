import SwiftUI

/// 车况页：/asd/v1/rt/data，字段名取自 lion/ConditionMapper
struct SnapshotView: View {
    @EnvironmentObject private var model: AppModel
    let vehicle: CheryAuth.Vehicle

    var body: some View {
        List {
            if model.snapshot.isEmpty {
                Section {
                    Text(model.busy ? "正在读取车况…" : "还没有车况数据")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section("实时车况") {
                    ForEach(model.snapshot) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }
            }
            Section {
                Button("重新读取") {
                    Task { await model.loadSnapshot(vin: vehicle.vin) }
                }
                .disabled(model.busy)
            }
        }
        .navigationTitle("车况")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadSnapshot(vin: vehicle.vin) }
        .task { if model.snapshot.isEmpty { await model.loadSnapshot(vin: vehicle.vin) } }
    }
}
