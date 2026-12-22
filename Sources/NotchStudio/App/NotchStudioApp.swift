import SwiftUI

@main
struct NotchStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        Settings {
            SettingsRootView().environmentObject(AppModel.shared)
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
