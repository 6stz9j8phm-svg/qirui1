import SwiftUI

@main
struct HajiruiApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(nil)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            Group {
                if model.phase == .loggedOut {
                    LoginView()
                } else {
                    GarageView()
                }
            }
            .tabItem { Label("车辆", systemImage: "car.fill") }

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 60)
                    .task(id: toast) {
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        model.toast = nil
                    }
            }
        }
    }
}
