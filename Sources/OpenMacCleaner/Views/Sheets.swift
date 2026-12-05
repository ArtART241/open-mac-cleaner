import CleanerCore
import SwiftUI

/// Shown when you tick an item that needs review: repeats exactly why the app is unsure.
struct ReviewConfirmSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    let item: CleanupItem

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 30)).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include an item that needs review?").font(.headline)
                    Text("Open Mac Cleaner isn't sure this is junk.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.title3.weight(.semibold))
                Text(item.subtitle).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Text(Format.bytes(item.size)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(item.reasons.enumerated()), id: \.offset) { _, r in
                    Label { Text(r.text).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: r.tone.symbol).foregroundStyle(r.tone.color)
                    }
                }
                if let hint = item.rebuildHint {
                    Label("To get it back: \(hint)", systemImage: "arrow.uturn.backward.circle").foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))

            Text(item.isCommand ? "This runs a command and can't be undone from the Trash."
                                : "It will be moved to the Trash, so you can still restore it from History until you empty the Trash.")
                .font(.callout).foregroundStyle(.secondary)

            HStack {
                if let first = item.targets.first {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([first.url]) }
                }
                Spacer()
                Button("Cancel", role: .cancel) { state.pendingReview = nil; dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Include") { state.confirmReview(); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .tint(.orange)
            }
        }
        .padding(22)
        .frame(width: 520)
    }
}

/// The final check before anything happens: exactly what, where and how.
struct CleanPreviewSheet: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = state.selectedItems.filter { $0.verdict != .protected }.sorted { $0.size > $1.size }
        let direct = items.filter { !$0.isCommand && state.settings.deleteRegenerableDirectly && $0.regenerable && $0.verdict == .safe }
        let commands = items.filter(\.isCommand)
        let trash = items.filter { i in !i.isCommand && !direct.contains { $0.id == i.id } }
        let reviewCount = items.filter { $0.verdict == .review }.count

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Clean \(items.count) item\(items.count == 1 ? "" : "s")?").font(.title2.weight(.semibold))
                Spacer()
                SizeText(bytes: items.map(\.size).reduce(0, +)).font(.title2.weight(.semibold)).foregroundStyle(.green)
            }
            if reviewCount > 0 {
                Label("\(reviewCount) of these needed your review and were included by you.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            List {
                group("Move to Trash (restorable)", "trash", trash)
                group("Delete directly (rebuilds itself)", "bolt", direct)
                group("Run cleanup commands", "terminal", commands)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 220, maxHeight: 340)

            Text("Every item is checked again right before it's touched. Anything that changed since the scan, or a project where something started running, is skipped.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(trash.isEmpty ? "Clean" : "Move to Trash") { state.clean() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(items.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 600)
    }

    @ViewBuilder
    private func group(_ title: String, _ symbol: String, _ items: [CleanupItem]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { i in
                    HStack {
                        Image(systemName: i.verdict.symbol).foregroundStyle(i.verdict.color).imageScale(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(i.title).lineLimit(1).truncationMode(.middle)
                            Text(i.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        SizeText(bytes: i.size).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Label("\(title) · \(Format.bytes(items.map(\.size).reduce(0, +)))", systemImage: symbol)
            }
        }
    }
}
