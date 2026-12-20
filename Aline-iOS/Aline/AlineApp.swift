import SwiftUI

@main
struct AlineApp: App {
    @UIApplicationDelegateAdaptor(AlinePushDelegate.self) private var pushDelegate
    var body: some Scene {
        WindowGroup {
            MainAppView()
                .environment(\.colorScheme, .light)
        }
    }
}


