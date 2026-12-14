import SwiftUI

let dev = true

@main
struct PengAlarmApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: AlarmKitService.controller)
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { AlarmKitService.resumeMonitoring() }
        }
    }
}
