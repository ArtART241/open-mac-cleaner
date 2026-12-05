import AppKit
import CleanerCore
import SwiftUI

/// Development aid: `OMC_SNAPSHOT_DIR=/path ./OpenMacCleaner` scans, renders each main screen in
/// light and dark mode to PNGs, then quits. The app draws its own window, so no Screen Recording
/// permission is needed. Does nothing unless the variable is set.
/// With `OMC_DEMO_HOME=/path` it scans that folder instead of your home (see scripts/make-demo-home.sh),
/// so the screenshots don't show your own projects.
@MainActor
enum Snapshotter {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["OMC_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static func runIfRequested(_ state: AppState) {
        guard let dir = directory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let demo = ProcessInfo.processInfo.environment["OMC_DEMO_HOME"] {
            let home = URL(fileURLWithPath: Paths.real(demo))
            state.demoHome = home
            Paths.displayHome = home.path
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            await capture(state, "0-start", in: dir)
            state.scan()
            while state.phase == .scanning { try? await Task.sleep(for: .milliseconds(300)) }
            try? await Task.sleep(for: .seconds(1))
            let routes: [(String, Route)] = [
                ("1-overview", .overview),
                ("2-build-output", .category(.devArtifacts)),
                ("3-dev-caches", .category(.toolCaches)),
                ("4-leftovers", .category(.appLeftovers)),
                ("5-settings", .settings),
            ]
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                NSApp.appearance = NSAppearance(named: appearance)
                for (name, route) in routes {
                    state.route = route
                    try? await Task.sleep(for: .milliseconds(700))
                    await capture(state, "\(name)-\(appearance == .aqua ? "light" : "dark")", in: dir)
                }
            }
            // The review sheet, opened on the first review item.
            NSApp.appearance = NSAppearance(named: .aqua)
            if let review = state.allItems.first(where: { $0.verdict == .review && $0.category == .devArtifacts }) {
                state.route = .category(.devArtifacts)
                state.pendingReview = review
                try? await Task.sleep(for: .milliseconds(900))
                await capture(state, "6-review-sheet", in: dir, includeSheet: true)
                state.pendingReview = nil
            }
            state.showCleanPreview = true
            try? await Task.sleep(for: .milliseconds(900))
            await capture(state, "7-clean-preview", in: dir, includeSheet: true)
            state.showCleanPreview = false
            print("snapshots written to \(dir.path)")
            NSApp.terminate(nil)
        }
    }

    private static func capture(_ state: AppState, _ name: String, in dir: URL, includeSheet: Bool = false) async {
        guard var window = NSApp.windows.first(where: { $0.isVisible && $0.className.contains("AppKitWindow") })
                ?? NSApp.windows.first(where: \.isVisible) else { return }
        if includeSheet, let sheet = window.attachedSheet { window = sheet }
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
