import SwiftUI
import AppKit

final class OneBookAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct OneBookMacApp: App {
    @NSApplicationDelegateAdaptor(OneBookAppDelegate.self) private var appDelegate
    @StateObject private var app = AppModel.shared

    var body: some Scene {
        WindowGroup("ONEBOOK") {
            MacRootView()
                .environmentObject(app)
                .tint(Palette.brand)
                .frame(minWidth: 980, minHeight: 660)
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
