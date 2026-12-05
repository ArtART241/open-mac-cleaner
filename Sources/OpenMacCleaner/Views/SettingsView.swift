import AppKit
import CleanerCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        Form {
            Section {
                ForEach(state.settings.projectRoots, id: \.self) { root in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.blue)
                        Text(root)
                        if !FileManager.default.fileExists(atPath: (root as NSString).expandingTildeInPath) {
                            Text("doesn't exist").font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button { state.settings.projectRoots.removeAll { $0 == root } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Folder…") {
                    if let p = pickFolder() { state.settings.projectRoots.append(p) }
                }
            } header: {
                Text("Project folders")
            } footer: {
                Text("Where your code lives. Build output (node_modules, target, .venv…) is searched for here.")
            }

            Section("Safety thresholds") {
                Stepper(value: $state.settings.inactivityDays, in: 1...365) {
                    LabeledContent("A project counts as active for", value: "\(state.settings.inactivityDays) days")
                }
                Stepper(value: $state.settings.logMinAgeDays, in: 1...365) {
                    LabeledContent("Logs and crash reports older than", value: "\(state.settings.logMinAgeDays) days")
                }
                Stepper(value: $state.settings.downloadsMinAgeDays, in: 7...730, step: 7) {
                    LabeledContent("Downloads untouched for", value: "\(state.settings.downloadsMinAgeDays) days")
                }
                Stepper(value: $state.settings.largeFileMinMB, in: 50...10_000, step: 50) {
                    LabeledContent("Large files from", value: "\(state.settings.largeFileMinMB) MB")
                }
                Stepper(value: $state.settings.largeFileMinAgeDays, in: 7...1000, step: 7) {
                    LabeledContent("…not opened for", value: "\(state.settings.largeFileMinAgeDays) days")
                }
            }

            Section {
                Toggle("Delete regenerable caches directly instead of moving them to the Trash",
                       isOn: $state.settings.deleteRegenerableDirectly)
            } header: {
                Text("Deleting")
            } footer: {
                Text("Only applies to items marked Safe that rebuild themselves (caches, build output). Frees space immediately, but they can't be restored from History.")
            }

            Section {
                ForEach(ItemCategory.allCases) { c in
                    Toggle(isOn: Binding(
                        get: { state.settings.enabledCategories.contains(c) },
                        set: { on in
                            if on { state.settings.enabledCategories = ItemCategory.allCases.filter { $0 == c || state.settings.enabledCategories.contains($0) } }
                            else { state.settings.enabledCategories.removeAll { $0 == c } }
                        })) {
                        Label { Text(c.title) } icon: { IconTile(symbol: c.symbol, tint: c.tint, size: 20) }
                    }
                }
            } header: {
                Text("Categories to scan")
            }

            Section {
                if state.settings.exclusions.isEmpty {
                    Text("Nothing excluded. Right-click an item and choose “Always Ignore” to add it here.")
                        .foregroundStyle(.secondary)
                }
                ForEach(state.settings.exclusions, id: \.self) { ex in
                    HStack {
                        Image(systemName: "eye.slash").foregroundStyle(.secondary)
                        Text(ex).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { state.settings.exclusions.removeAll { $0 == ex } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add Path…") { if let p = pickFolder() { state.settings.exclusions.append(p) } }
            } header: {
                Text("Never touch")
            }

            Section("Permissions") {
                LabeledContent("Full Disk Access") {
                    if state.hasFullDiskAccess {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open Privacy Settings") { state.openFullDiskAccessSettings() }
                    }
                }
            }

            Section("This app") {
                let f = state.appFootprint
                LabeledContent("App size", value: Format.bytes(f.app))
                LabeledContent("Own data (settings, history)", value: Format.bytes(f.data))
                LabeledContent("Data folder") {
                    Button("Show in Finder") { NSWorkspace.shared.open(AppPaths.supportDirectory) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    private func pickFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Paths.abbreviate(url.path)
    }
}
