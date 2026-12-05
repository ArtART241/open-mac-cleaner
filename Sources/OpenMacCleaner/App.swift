import AppKit
import CleanerCore
import SwiftUI

@main
struct OpenMacCleanerApp: App {
    @ViewState private var state = AppState()

    init() {
        // Lets `swift run` show a regular app with a Dock icon and menu bar.
        NSApplication.shared.setActivationPolicy(.regular)
        Notifier.requestPermission()
    }

    var body: some Scene {
        WindowGroup("Open Mac Cleaner") {
            ContentView()
                .environment(state)
                .frame(minWidth: 880, minHeight: 580)
                .onAppear {
                    NSApp.activate(ignoringOtherApps: true)
                    Snapshotter.runIfRequested(state)
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { state.route = .settings }.keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .newItem) {
                Button("Scan") { state.scan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(state.phase != .idle)
            }
        }
    }
}
