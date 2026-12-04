import SwiftUI

@main
struct DeyliApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
                .onAppear { model.boot() }
                .onChange(of: phase) { _, value in if value == .background { model.enteredBackground() } }
        }
    }
}
