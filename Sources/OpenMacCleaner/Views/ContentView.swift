import CleanerCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            Group {
                switch state.route ?? .overview {
                case .overview: OverviewView()
                case .category(let c): CategoryView(category: c)
                case .history: HistoryView()
                case .settings: SettingsView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !state.selection.isEmpty || state.phase == .cleaning { CleanBar() }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if state.phase == .scanning {
                    Button { state.cancelScan() } label: { Label("Stop", systemImage: "stop.fill") }
                        .help("Stop scanning")
                } else {
                    Button { state.scan() } label: { Label("Scan", systemImage: "arrow.clockwise") }
                        .disabled(state.phase != .idle)
                        .help("Scan again (⌘R)")
                }
            }
        }
        .sheet(item: $state.pendingReview) { item in ReviewConfirmSheet(item: item) }
        .sheet(isPresented: $state.showCleanPreview) { CleanPreviewSheet() }
    }
}

struct Sidebar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        List(selection: $state.route) {
            Label("Overview", systemImage: "gauge.with.dots.needle.33percent").tag(Route.overview)

            Section("Categories") {
                ForEach(state.settings.enabledCategories) { c in
                    HStack(spacing: 8) {
                        IconTile(symbol: c.symbol, tint: c.tint, size: 22)
                        Text(c.shortTitle)
                        Spacer()
                        if state.running.contains(c) {
                            ProgressView().controlSize(.small)
                        } else if state.hasScanned {
                            let total = state.bytes(c, .safe) + state.bytes(c, .review)
                            if total > 0 {
                                SizeText(bytes: total).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tag(Route.category(c))
                }
            }

            Section("Activity") {
                Label("History", systemImage: "clock.arrow.circlepath").tag(Route.history)
                Label("Settings", systemImage: "gearshape").tag(Route.settings)
            }
        }
        .listStyle(.sidebar)
    }
}

/// Bottom bar with the selection total and the Clean button.
struct CleanBar: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 12) {
            if let p = state.cleaningProgress {
                ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                    .frame(width: 160)
                Text("Cleaning \(p.title)…").lineLimit(1).foregroundStyle(.secondary)
            } else if state.phase == .cleaning {
                ProgressView().controlSize(.small)
                Text("Cleaning…").foregroundStyle(.secondary)
            } else {
                let selected = state.selectedItems
                let reviewCount = selected.filter { $0.verdict == .review }.count
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(selected.count) item\(selected.count == 1 ? "" : "s") selected · \(Format.bytes(state.selectedBytes))")
                        .font(.headline).monospacedDigit()
                    if reviewCount > 0 {
                        Label("\(reviewCount) of them needed your review", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Text("Only items marked Safe").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button("Deselect All") { state.selection = [] }
                .disabled(state.phase != .idle)
            Button {
                state.showCleanPreview = true
            } label: {
                Label("Clean…", systemImage: "sparkles")
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(state.phase != .idle || state.selection.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
