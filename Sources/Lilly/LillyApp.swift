import SwiftUI

@main
struct LillyApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var updater = UpdaterController()

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(updater)
                .preferredColorScheme(model.appearance.colorScheme)
                .task { await model.start() }
        }
        .defaultSize(width: 1400, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(updater)
                .preferredColorScheme(model.appearance.colorScheme)
        } label: {
            let severity = model.largestActiveSession.map(model.severity(for:)) ?? .normal
            let title: String = if let job = model.runningWorkflows.first {
                if let progress = job.measuredProgress {
                    "Lilly · \(job.stage.title) \(Int(progress * 100))%"
                } else {
                    "Lilly · \(job.stage.title)"
                }
            } else if model.monitoringPaused {
                "Lilly · Paused"
            } else if model.errorMessage != nil {
                "Lilly · Needs help"
            } else {
                "Lilly · \(model.largestActiveSession?.fileSize?.lillyFileSize ?? "Ready")"
            }
            Label(title, systemImage: severity.symbol)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(updater)
                .preferredColorScheme(model.appearance.colorScheme)
        }
    }
}
