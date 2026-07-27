import SwiftUI

@main
struct LillyApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(model)
                .task { await model.start() }
        }
        .defaultSize(width: 1400, height: 820)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            let severity = model.largestActiveSession.map(model.severity(for:)) ?? .normal
            Label("Lilly", systemImage: severity.symbol)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
        }
    }
}
