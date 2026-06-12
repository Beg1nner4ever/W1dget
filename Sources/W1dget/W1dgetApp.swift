import SwiftUI

@main
struct W1dgetApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("W1dget") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 920, minHeight: 620)
        }
    }
}
