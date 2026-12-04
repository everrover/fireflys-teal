import SwiftUI

@main
struct DeyliApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
                .onAppear { model.boot(); Self.sizeMacWindow() }
                .onChange(of: phase) { _, value in
                    if value == .background { model.enteredBackground() } else if value == .active { model.becameActive() }
                }
        }
    }

    /// Mac: open at a laptop-friendly size with the sidebar layout, and never narrower than it.
    private static func sizeMacWindow() {
        #if targetEnvironment(macCatalyst)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 760, height: 560)
            scene.title = "fileER"
        }
        #endif
    }
}
