import Charts
import CleanerCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var state
    @ViewState private var confirmEmptyTrash = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !state.hasFullDiskAccess {
                    Banner(kind: .warning,
                           text: "Without Full Disk Access some app data and caches can't be measured, so they're skipped.",
                           actionTitle: "Open Settings", action: state.openFullDiskAccessSettings)
                }
                if let r = state.lastResult { ResultBanner(summary: r) }

                header

                if state.hasScanned {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(state.settings.enabledCategories) { c in CategoryCard(category: c) }
                    }
                }

                trashCard
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .confirmationDialog("Empty the Trash?", isPresented: $confirmEmptyTrash) {
            Button("Empty Trash", role: .destructive) { state.emptyTrash() }
        } message: {
            Text("This permanently deletes \(Format.bytes(state.trashSize ?? 0)) and can't be undone. Items cleaned by this app can no longer be restored afterwards.")
        }
    }

    private var header: some View {
        Card {
            HStack(alignment: .center, spacing: 28) {
                DiskRing()
                    .frame(width: 190, height: 190)
                VStack(alignment: .leading, spacing: 10) {
                    Text(state.disk.name).font(.subheadline).foregroundStyle(.secondary)
                    Text("\(Format.bytes(state.disk.available)) available of \(Format.bytes(state.disk.total))")
                        .font(.title3.weight(.medium)).monospacedDigit()

                    if state.phase == .scanning {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(currentProgress).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .padding(.top, 6)
                    } else if state.lastScan == nil {
                        Text("Find caches, build output and leftovers you can safely remove. Nothing is deleted without your confirmation.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button { state.scan() } label: {
                            Label("Scan My Mac", systemImage: "magnifyingglass").padding(.horizontal, 10)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 4)
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Format.bytes(state.bytes(nil, .safe))).font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(.green).monospacedDigit()
                            Text("safe to clean").font(.title3).foregroundStyle(.secondary)
                        }
                        Label("\(Format.bytes(state.bytes(nil, .review))) more needs your review", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        if let d = state.lastScan {
                            Text("Last scan: \(Format.age(d))").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var currentProgress: String {
        state.settings.enabledCategories.compactMap { state.progress[$0] }.first ?? "Scanning…"
    }

    @ViewBuilder private var trashCard: some View {
        if let t = state.trashSize, t > 0 {
            Card {
                HStack(spacing: 14) {
                    IconTile(symbol: "trash", tint: .gray, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Trash").font(.headline)
                        Text("\(Format.bytes(t)) is still using disk space. Cleaned items stay restorable until you empty it.")
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    Button("Empty Trash…", role: .destructive) { confirmEmptyTrash = true }
                }
            }
        }
    }
}

struct DiskRing: View {
    @Environment(AppState.self) private var state

    struct Slice: Identifiable {
        let id: String
        let bytes: Int64
        let color: Color
    }

    private var slices: [Slice] {
        let safe = state.bytes(nil, .safe)
        let review = state.bytes(nil, .review)
        let other = max(state.disk.used - safe - review, 0)
        return [
            Slice(id: "Used", bytes: other, color: .secondary.opacity(0.55)),
            Slice(id: "Safe to clean", bytes: safe, color: .green),
            Slice(id: "Needs review", bytes: review, color: .orange),
            Slice(id: "Free", bytes: state.disk.available, color: .secondary.opacity(0.15)),
        ]
    }

    var body: some View {
        ZStack {
            Chart(slices) { s in
                SectorMark(angle: .value("Bytes", s.bytes), innerRadius: .ratio(0.72), angularInset: 1.2)
                    .cornerRadius(3)
                    .foregroundStyle(s.color)
            }
            .chartLegend(.hidden)
            VStack(spacing: 2) {
                let pct = state.disk.total > 0 ? Double(state.disk.used) / Double(state.disk.total) : 0
                Text(pct, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("used").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk usage")
        .animation(.smooth, value: state.bytes(nil, .safe))
    }
}

struct CategoryCard: View {
    @Environment(AppState.self) private var state
    let category: ItemCategory

    var body: some View {
        Button { state.route = .category(category) } label: {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        IconTile(symbol: category.symbol, tint: category.tint, size: 30)
                        Text(category.title).font(.headline).lineLimit(1)
                        Spacer()
                        if state.running.contains(category) { ProgressView().controlSize(.small) }
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    let safe = state.bytes(category, .safe), review = state.bytes(category, .review)
                    Text(Format.bytes(safe + review))
                        .font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(safe + review > 0 ? .primary : .tertiary)
                    HStack(spacing: 6) {
                        countPill(.safe)
                        countPill(.review)
                        if state.count(category, .protected) > 0 { countPill(.protected) }
                        Spacer()
                    }
                    if let note = state.notes[category]?.first(where: { $0.kind == .warning }) {
                        Label(note.text, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func countPill(_ v: Verdict) -> some View {
        HStack(spacing: 4) {
            Image(systemName: v.symbol).imageScale(.small)
            Text("\(state.count(category, v))").monospacedDigit()
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(v.color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(v.color.opacity(0.12), in: Capsule())
        .help("\(state.count(category, v)) \(v.label.lowercased())")
    }
}

struct ResultBanner: View {
    @Environment(AppState.self) private var state
    let summary: ExecutionSummary

    var body: some View {
        let problems = summary.problems.count
        var parts: [String] = []
        if summary.trashedBytes > 0 { parts.append("Moved \(Format.bytes(summary.trashedBytes)) to the Trash") }
        if summary.freedBytes > 0 { parts.append("freed \(Format.bytes(summary.freedBytes))") }
        if problems > 0 { parts.append("\(problems) item\(problems == 1 ? "" : "s") skipped for safety (see History)") }
        let text = parts.isEmpty ? "Nothing was changed." : parts.joined(separator: ", ") + "."
        return Banner(kind: problems > 0 ? .warning : .success,
                      text: text + (summary.trashedBytes > 0 ? " The space is freed when you empty the Trash." : ""),
                      actionTitle: "History", action: { state.route = .history },
                      secondaryTitle: "Dismiss", secondary: { state.lastResult = nil })
    }
}
