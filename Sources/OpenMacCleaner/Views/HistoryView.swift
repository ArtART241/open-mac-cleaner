import CleanerCore
import SwiftUI

struct HistoryView: View {
    @Environment(AppState.self) private var state
    @ViewState private var error: String?

    private var days: [(Date, [AuditEntry])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: state.history) { cal.startOfDay(for: $0.date) }
        return grouped.sorted { $0.key > $1.key }
    }

    var body: some View {
        Group {
            if state.history.isEmpty {
                ContentUnavailableView("No history yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Everything Open Mac Cleaner removes is recorded here, so you can see what happened and restore it from the Trash."))
            } else {
                List {
                    ForEach(days, id: \.0) { day, entries in
                        Section(day.formatted(date: .complete, time: .omitted)) {
                            ForEach(entries) { e in row(e) }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("History")
        .onAppear { state.refreshHistory() }
        .alert("Couldn't restore", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func row(_ e: AuditEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol(e.kind)).foregroundStyle(color(e.kind)).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).lineLimit(1)
                Text(e.originalPath.map { Paths.abbreviate($0) } ?? e.detail?.components(separatedBy: "\n").first ?? "")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if (e.kind == .skipped || e.kind == .failed), let d = e.detail {
                    Text(d).font(.caption).foregroundStyle(.orange).lineLimit(2)
                }
            }
            Spacer()
            Text(label(e.kind)).font(.caption).foregroundStyle(.secondary)
            if e.size > 0 { SizeText(bytes: e.size).frame(width: 80, alignment: .trailing) }
            Text(e.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                .frame(width: 60, alignment: .trailing)
            if state.isRestorable(e) {
                Button("Restore") { error = state.restore(e) }.controlSize(.small)
            } else {
                Color.clear.frame(width: 60, height: 1)
            }
        }
        .padding(.vertical, 2)
    }

    private func symbol(_ k: AuditEntry.Kind) -> String {
        switch k {
        case .trashed: "trash"
        case .deleted: "bolt"
        case .command: "terminal"
        case .restored: "arrow.uturn.backward"
        case .skipped: "hand.raised"
        case .failed: "xmark.octagon"
        }
    }

    private func color(_ k: AuditEntry.Kind) -> Color {
        switch k {
        case .trashed, .deleted, .command: .secondary
        case .restored: .blue
        case .skipped: .orange
        case .failed: .red
        }
    }

    private func label(_ k: AuditEntry.Kind) -> String {
        switch k {
        case .trashed: "Moved to Trash"
        case .deleted: "Deleted"
        case .command: "Command"
        case .restored: "Restored"
        case .skipped: "Skipped"
        case .failed: "Failed"
        }
    }
}
