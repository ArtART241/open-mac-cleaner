import Foundation

public enum ItemCategory: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case devArtifacts
    case toolCaches
    case docker
    case systemJunk
    case appLeftovers
    case largeFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .devArtifacts: "Project Build Output"
        case .toolCaches: "Developer Caches"
        case .docker: "Docker"
        case .systemJunk: "System Junk"
        case .appLeftovers: "App Leftovers"
        case .largeFiles: "Large & Old Files"
        }
    }

    public var shortTitle: String {
        switch self {
        case .devArtifacts: "Build Output"
        case .toolCaches: "Dev Caches"
        case .docker: "Docker"
        case .systemJunk: "System Junk"
        case .appLeftovers: "Leftovers"
        case .largeFiles: "Large Files"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .devArtifacts: "hammer"
        case .toolCaches: "shippingbox"
        case .docker: "cube.transparent"
        case .systemJunk: "doc.badge.gearshape"
        case .appLeftovers: "app.dashed"
        case .largeFiles: "externaldrive"
        }
    }

    public var blurb: String {
        switch self {
        case .devArtifacts:
            "node_modules, target, .venv, .build and similar folders inside your projects. They can be rebuilt with one command."
        case .toolCaches:
            "Download and build caches of npm, pip, Maven, Gradle, CocoaPods, Homebrew, Xcode and editors, plus old toolchain versions."
        case .docker:
            "Dangling images, build cache, stopped containers and unused volumes, cleaned through the docker CLI."
        case .systemJunk:
            "Application caches, old logs and crash reports, and old files in Downloads."
        case .appLeftovers:
            "Settings and data left behind by apps that are no longer installed."
        case .largeFiles:
            "Big files in your home folder that you haven't opened for a long time."
        }
    }
}
