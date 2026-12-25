import SwiftUI

@main
struct ARNAApp: App {
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .environmentObject(model.auth)
                .environmentObject(model.alarms)
                .environmentObject(model.workouts)
                // Профиль → Настройки → Планы lists and edits the alarms in place.
                .environmentObject(model.plans)
        }
    }
}
