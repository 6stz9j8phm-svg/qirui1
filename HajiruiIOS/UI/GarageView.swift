import SwiftUI

struct GarageView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                if model.vehicles.isEmpty {
                    Section {
                        Text(model.busy ? "正在拉取车辆…" : "还没有车辆，下拉刷新重试")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(model.vehicles) { v in
                    NavigationLink {
                        VehicleView(vehicle: v)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(v.name).font(.headline)
                            Text([v.model, v.plate].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(v.vin).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .navigationTitle("我的车库")
            .refreshable { await model.loadVehicles() }
            .task { if model.vehicles.isEmpty { await model.loadVehicles() } }
        }
    }
}
