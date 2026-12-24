import SwiftUI
import AppKit

@main
struct TimeFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()
    @StateObject private var pomodoro = PomodoroManager()

    var body: some Scene {
        WindowGroup("TimeFlow") {
            RootView()
                .environmentObject(app)
                .environmentObject(pomodoro)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1080, height: 700)
        .windowResizability(.contentMinSize)
    }
}
