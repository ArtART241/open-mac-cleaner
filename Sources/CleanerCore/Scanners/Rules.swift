import Foundation

/// A build-output folder inside a project.
struct ArtifactRule: Sendable {
    let id: String
    let names: Set<String>
    let label: String
    /// The parent must contain at least one of these (supports `*.ext`). Empty = no requirement.
    let markers: [String]
    /// The folder itself must contain one of these.
    let mustContain: [String]
    let verdict: Verdict
    /// The name is also used for real files (`build`, `dist`); only Safe when git ignores it.
    let ambiguous: Bool
    let hint: String

    init(_ id: String, _ names: Set<String>, _ label: String, markers: [String] = [], mustContain: [String] = [],
         verdict: Verdict = .safe, ambiguous: Bool = false, hint: String) {
        self.id = id
        self.names = names
        self.label = label
        self.markers = markers
        self.mustContain = mustContain
        self.verdict = verdict
        self.ambiguous = ambiguous
        self.hint = hint
    }

    func matches(name: String, path: String, siblings: Set<String>) -> Bool {
        guard names.contains(name) else { return false }
        if !markers.isEmpty, !markers.contains(where: { Self.match($0, in: siblings) }) { return false }
        if !mustContain.isEmpty, !mustContain.contains(where: { DirectorySizer.exists(path + "/" + $0) }) { return false }
        return true
    }

    static func match(_ marker: String, in names: Set<String>) -> Bool {
        if marker.hasPrefix("*.") {
            let ext = String(marker.dropFirst(1))
            return names.contains { $0.hasSuffix(ext) }
        }
        return names.contains(marker)
    }
}

enum Rules {
    static let js = ["package.json"]
    static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]

    /// Order matters: first match wins.
    static let artifacts: [ArtifactRule] = [
        ArtifactRule("node_modules", ["node_modules"], "Node.js dependencies", markers: js,
                     hint: "npm install (or pnpm / yarn / bun install)"),
        ArtifactRule("cargo-target", ["target"], "Rust build output", markers: ["Cargo.toml"], hint: "cargo build"),
        ArtifactRule("maven-target", ["target"], "Maven build output", markers: ["pom.xml"], hint: "mvn package"),
        ArtifactRule("python-venv", [".venv", "venv", "env"], "Python virtual environment",
                     mustContain: ["pyvenv.cfg"],
                     hint: "python -m venv .venv && pip install -r requirements.txt (or uv sync / poetry install)"),
        ArtifactRule("swiftpm-build", [".build"], "Swift Package Manager build output", markers: ["Package.swift"], hint: "swift build"),
        ArtifactRule("next", [".next"], "Next.js build cache", markers: js, hint: "next build / next dev"),
        ArtifactRule("nuxt", [".nuxt", ".output"], "Nuxt build output", markers: js, hint: "nuxt build / nuxt dev"),
        ArtifactRule("sveltekit", [".svelte-kit"], "SvelteKit build output", markers: js, hint: "vite build / vite dev"),
        ArtifactRule("js-caches", [".turbo", ".parcel-cache", ".angular", ".expo", ".vite", ".docusaurus"], "JavaScript tool cache",
                     markers: js, hint: "recreated on the next build"),
        ArtifactRule("gradle-project", [".gradle"], "Gradle project cache", markers: gradle, hint: "gradle build"),
        ArtifactRule("dart-tool", [".dart_tool"], "Dart/Flutter tool cache", markers: ["pubspec.yaml"], hint: "flutter pub get"),
        ArtifactRule("py-caches", [".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox", ".nox", ".hypothesis"], "Python tool cache",
                     hint: "recreated on the next run"),
        ArtifactRule("xcode-derived", ["DerivedData"], "Xcode build output", markers: ["*.xcodeproj", "*.xcworkspace"],
                     hint: "rebuilt by Xcode"),
        ArtifactRule("zig", [".zig-cache", "zig-cache", "zig-out"], "Zig build output", markers: ["build.zig"], hint: "zig build"),
        ArtifactRule("cmake", ["cmake-build-debug", "cmake-build-release"], "CMake build folder", markers: ["CMakeLists.txt"],
                     hint: "rebuilt by your IDE / cmake"),
        ArtifactRule("elixir-build", ["_build"], "Elixir build output", markers: ["mix.exs"], hint: "mix compile"),

        // Ambiguous names: these folders are often build output, but sometimes they hold real,
        // committed content. They start as "review" and only become "safe" if git ignores them.
        ArtifactRule("cocoapods", ["Pods"], "CocoaPods dependencies", markers: ["Podfile"], verdict: .review, ambiguous: true,
                     hint: "pod install"),
        ArtifactRule("build-dir", ["build"], "Build output", markers: gradle + ["CMakeLists.txt", "package.json", "setup.py",
                                                                              "pyproject.toml", "pubspec.yaml", "Package.swift"],
                     verdict: .review, ambiguous: true, hint: "rebuild with the project's build command"),
        ArtifactRule("dist-dir", ["dist"], "Distribution build", markers: ["package.json", "setup.py", "pyproject.toml"],
                     verdict: .review, ambiguous: true, hint: "rebuild with the project's build command"),
        ArtifactRule("out-dir", ["out"], "Build output", markers: ["package.json", "tsconfig.json"], verdict: .review, ambiguous: true,
                     hint: "rebuild with the project's build command"),
        ArtifactRule("dotnet", ["bin", "obj"], ".NET build output", markers: ["*.csproj", "*.fsproj", "*.vbproj"],
                     verdict: .review, ambiguous: true, hint: "dotnet build"),
        ArtifactRule("coverage", ["coverage", ".nyc_output", "htmlcov"], "Test coverage report", markers: js + ["pyproject.toml", "setup.py"],
                     verdict: .review, ambiguous: true, hint: "re-run your tests with coverage"),
        ArtifactRule("elixir-deps", ["deps"], "Elixir dependencies", markers: ["mix.exs"], verdict: .review, ambiguous: true,
                     hint: "mix deps.get"),
        ArtifactRule("terraform", [".terraform"], "Terraform providers & modules", markers: ["*.tf"], verdict: .review,
                     hint: "terraform init"),
        // Vendored dependencies are sometimes patched by hand, so never upgraded automatically.
        ArtifactRule("vendor", ["vendor"], "Vendored dependencies", markers: ["composer.json", "Gemfile", "go.mod"],
                     verdict: .review, hint: "composer install / bundle install / go mod vendor"),
    ]

    /// Names that are clearly dependency folders even without a marker next to them.
    /// Found without a marker, they're reported as "review" (orphaned).
    static let orphanNames: Set<String> = ["node_modules", "Pods", "DerivedData"]

    /// Folders the project walker never descends into.
    static let doNotDescend: Set<String> = [
        ".git", ".hg", ".svn", "Library", ".Trash", ".cache", ".npm", ".m2", ".gradle", ".cargo", ".rustup",
        ".pyenv", ".nvm", ".cocoapods", ".docker", "__pycache__", ".idea", ".vscode", ".history",
    ]
    static let packageExtensions: Set<String> = [
        "app", "xcodeproj", "xcworkspace", "bundle", "framework", "photoslibrary", "xcassets", "playground", "pkg", "dSYM",
    ]
}

/// A cache folder of a developer tool.
struct CacheRule: Sendable {
    let id: String
    let label: String
    /// Home-relative paths; all existing ones become targets of one item.
    let paths: [String]
    let verdict: Verdict
    let regenerable: Bool
    let why: String
    let hint: String?
    var blocking: [String] = []
    var ownerBundleID: String?
    var ownerAppNames: [String] = []
    /// Each child folder becomes its own item (e.g. iOS DeviceSupport versions).
    var perChild = false
}

extension Rules {
    static let jetbrains = ["idea", "webstorm", "pycharm", "goland", "clion", "rider", "rustrover", "phpstorm", "datagrip", "studio"]

    static let caches: [CacheRule] = [
        // JavaScript
        CacheRule(id: "npm-cache", label: "npm download cache", paths: [".npm/_cacache"], verdict: .safe, regenerable: true,
                  why: "npm's download cache; packages are fetched again when needed", hint: "downloaded again on next npm install",
                  blocking: ["npm"]),
        CacheRule(id: "yarn-cache", label: "Yarn cache", paths: ["Library/Caches/Yarn", ".yarn/berry/cache"], verdict: .safe, regenerable: true,
                  why: "Yarn's download cache", hint: "downloaded again on next yarn install", blocking: ["yarn"]),
        CacheRule(id: "bun-cache", label: "Bun install cache", paths: [".bun/install/cache"], verdict: .safe, regenerable: true,
                  why: "Bun's package cache", hint: "downloaded again on next bun install", blocking: ["bun"]),
        CacheRule(id: "node-gyp", label: "node-gyp headers", paths: ["Library/Caches/node-gyp", ".node-gyp"], verdict: .safe, regenerable: true,
                  why: "Node.js headers for native modules", hint: "downloaded again when needed"),
        CacheRule(id: "typescript-cache", label: "TypeScript type cache", paths: ["Library/Caches/typescript"], verdict: .safe, regenerable: true,
                  why: "Automatic type acquisition cache of editors", hint: "recreated automatically"),
        CacheRule(id: "playwright", label: "Playwright browsers", paths: ["Library/Caches/ms-playwright"], verdict: .review, regenerable: true,
                  why: "Browser binaries for Playwright tests; large to download again", hint: "npx playwright install"),

        // Python
        CacheRule(id: "pip-cache", label: "pip cache", paths: ["Library/Caches/pip"], verdict: .safe, regenerable: true,
                  why: "pip's wheel and HTTP cache", hint: "downloaded again on next pip install", blocking: ["pip", "pip3"]),
        CacheRule(id: "uv-cache", label: "uv cache", paths: [".cache/uv", "Library/Caches/uv"], verdict: .safe, regenerable: true,
                  why: "uv's package cache", hint: "downloaded again on next uv sync", blocking: ["uv"]),
        CacheRule(id: "poetry-cache", label: "Poetry cache", paths: ["Library/Caches/pypoetry/cache", "Library/Caches/pypoetry/artifacts"],
                  verdict: .safe, regenerable: true, why: "Poetry's download cache", hint: "downloaded again on next poetry install",
                  blocking: ["poetry"]),
        CacheRule(id: "poetry-venvs", label: "Poetry virtualenvs", paths: ["Library/Caches/pypoetry/virtualenvs"], verdict: .review,
                  regenerable: true, why: "Virtual environments of your Poetry projects", hint: "poetry install", perChild: true),

        // JVM
        CacheRule(id: "gradle-caches", label: "Gradle caches", paths: [".gradle/caches"], verdict: .safe, regenerable: true,
                  why: "Gradle's dependency and build cache", hint: "downloaded again on next build", blocking: ["java", "gradle"]),
        CacheRule(id: "gradle-wrappers", label: "Gradle wrapper distributions", paths: [".gradle/wrapper/dists"], verdict: .review,
                  regenerable: true, why: "Gradle versions downloaded by ./gradlew; projects re-download the version they need",
                  hint: "./gradlew downloads it again", perChild: true),
        CacheRule(id: "maven-repo", label: "Maven local repository", paths: [".m2/repository"], verdict: .review, regenerable: true,
                  why: "All Maven dependencies ever downloaded. Can be re-downloaded, but that is slow and may include locally installed (mvn install) artifacts",
                  hint: "downloaded again on next mvn build", blocking: ["java", "mvn"]),

        // Apple
        CacheRule(id: "xcode-deriveddata", label: "Xcode DerivedData", paths: ["Library/Developer/Xcode/DerivedData"], verdict: .safe,
                  regenerable: true, why: "Xcode's build products and indexes", hint: "rebuilt by Xcode on next build",
                  blocking: ["xcodebuild", "Xcode", "SourceKitService"]),
        CacheRule(id: "xcode-cache", label: "Xcode caches", paths: ["Library/Caches/com.apple.dt.Xcode"], verdict: .safe, regenerable: true,
                  why: "Xcode's own cache", hint: "recreated by Xcode", blocking: ["Xcode"]),
        CacheRule(id: "simulator-caches", label: "Simulator caches", paths: ["Library/Developer/CoreSimulator/Caches"], verdict: .safe,
                  regenerable: true, why: "Simulator dyld and runtime caches", hint: "recreated when a simulator boots",
                  blocking: ["Simulator", "launchd_sim"]),
        CacheRule(id: "xcode-archives", label: "Xcode Archives", paths: ["Library/Developer/Xcode/Archives"], verdict: .review,
                  regenerable: false,
                  why: "Archives contain the dSYMs you need to symbolicate crash reports of builds you shipped", hint: nil, perChild: true),
        CacheRule(id: "ios-devicesupport", label: "Device support files", paths: ["Library/Developer/Xcode/iOS DeviceSupport",
                                                                                   "Library/Developer/Xcode/watchOS DeviceSupport"],
                  verdict: .review, regenerable: true,
                  why: "Debug symbols copied from a connected device; only needed for devices on that OS version",
                  hint: "copied again when you connect a device with this version", perChild: true),
        CacheRule(id: "cocoapods-cache", label: "CocoaPods cache", paths: ["Library/Caches/CocoaPods"], verdict: .safe, regenerable: true,
                  why: "Downloaded pod sources", hint: "downloaded again on next pod install", blocking: ["pod"]),
        CacheRule(id: "cocoapods-repos", label: "CocoaPods spec repos", paths: [".cocoapods/repos"], verdict: .review, regenerable: true,
                  why: "Cloned podspec repositories (CDN is used by default nowadays)", hint: "pod repo update", blocking: ["pod"]),
        CacheRule(id: "swiftpm-cache", label: "SwiftPM cache", paths: ["Library/Caches/org.swift.swiftpm"], verdict: .safe, regenerable: true,
                  why: "Swift Package Manager's repository cache", hint: "fetched again on next build", blocking: ["swift-build", "swift-package"]),

        // Other languages
        CacheRule(id: "go-build", label: "Go build cache", paths: ["Library/Caches/go-build"], verdict: .safe, regenerable: true,
                  why: "Go's compiler cache", hint: "recreated on next go build", blocking: ["go"]),
        CacheRule(id: "go-mod", label: "Go module cache", paths: ["go/pkg/mod"], verdict: .review, regenerable: true,
                  why: "Downloaded Go modules", hint: "go mod download", blocking: ["go", "gopls"]),
        CacheRule(id: "cargo-registry", label: "Cargo registry cache", paths: [".cargo/registry/cache", ".cargo/registry/src", ".cargo/git/checkouts"],
                  verdict: .safe, regenerable: true, why: "Downloaded crate sources", hint: "downloaded again on next cargo build",
                  blocking: ["cargo", "rust-analyzer"]),
        CacheRule(id: "composer-cache", label: "Composer cache", paths: ["Library/Caches/composer", ".composer/cache"], verdict: .safe,
                  regenerable: true, why: "Composer's download cache", hint: "downloaded again on next composer install"),
        CacheRule(id: "gem-cache", label: "Bundler cache", paths: [".bundle/cache"], verdict: .safe, regenerable: true,
                  why: "Bundler's gem download cache", hint: "downloaded again on next bundle install"),

        // Editors
        CacheRule(id: "vscode-cache", label: "VS Code caches", paths: [
            "Library/Application Support/Code/Cache", "Library/Application Support/Code/CachedData",
            "Library/Application Support/Code/CachedExtensionVSIXs", "Library/Application Support/Code/Code Cache",
            "Library/Application Support/Code/GPUCache", "Library/Application Support/Code/logs",
            "Library/Application Support/Code/Service Worker/CacheStorage",
        ], verdict: .safe, regenerable: true, why: "Editor caches and logs; your settings and extensions are not touched",
                  hint: "recreated when VS Code starts", ownerBundleID: "com.microsoft.VSCode", ownerAppNames: ["Code", "Visual Studio Code"]),
        CacheRule(id: "cursor-cache", label: "Cursor caches", paths: [
            "Library/Application Support/Cursor/Cache", "Library/Application Support/Cursor/CachedData",
            "Library/Application Support/Cursor/CachedExtensionVSIXs", "Library/Application Support/Cursor/Code Cache",
            "Library/Application Support/Cursor/GPUCache", "Library/Application Support/Cursor/logs",
        ], verdict: .safe, regenerable: true, why: "Editor caches and logs; your settings and extensions are not touched",
                  hint: "recreated when Cursor starts", ownerAppNames: ["Cursor"]),
        CacheRule(id: "jetbrains-cache", label: "JetBrains IDE caches", paths: ["Library/Caches/JetBrains"],
                  verdict: .safe, regenerable: true, why: "Index and system caches of JetBrains IDEs",
                  hint: "re-indexed on next start (can take a few minutes)", blocking: jetbrains, perChild: true),

        // Containers
        CacheRule(id: "podman-machine-cache", label: "Podman VM image downloads", paths: [
            ".local/share/containers/podman/machine/applehv/cache", ".local/share/containers/podman/machine/libkrun/cache",
            ".local/share/containers/podman/machine/qemu/cache",
        ], verdict: .safe, regenerable: true,
                  why: "Compressed VM images Podman downloaded to create machines; your running machine's disk is separate and untouched",
                  hint: "downloaded again by podman machine init", blocking: ["podman", "vfkit", "krunkit", "gvproxy"]),

        // Misc
        CacheRule(id: "dot-cache", label: "~/.cache entries", paths: [".cache"], verdict: .review, regenerable: true,
                  why: "Generic cache folder used by many CLI tools. Usually safe, but some tools keep models or state here (e.g. Hugging Face)",
                  hint: "recreated by the tool that uses it", perChild: true),
    ]

    /// `~/Library/Caches` children handled by tool rules above; the system-junk scanner skips them.
    static let cacheChildrenOwnedByTools: Set<String> = [
        "Yarn", "node-gyp", "typescript", "ms-playwright", "pip", "uv", "pypoetry", "com.apple.dt.Xcode", "CocoaPods",
        "org.swift.swiftpm", "go-build", "composer", "JetBrains", "Homebrew",
    ]
}
