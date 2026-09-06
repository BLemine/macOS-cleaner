import SwiftUI

@main
struct MacCleanerApp: App {
    @NSApplicationDelegateAdaptor(MacCleanerAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            AppView()
                .frame(minWidth: 980, minHeight: 640)
        }
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
        }
    }
}

@MainActor
final class MacCleanerAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Load the compiled icon directly so the running Dock tile does not depend
        // on Launch Services' cached icon for a previous development build.
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: url) else { return }
        NSApplication.shared.applicationIconImage = icon
    }
}
