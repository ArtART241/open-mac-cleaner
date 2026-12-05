import AppKit
import CleanerCore
import SwiftUI

struct CategoryView: View {
    @Environment(AppState.self) private var state
    let category: ItemCategory
    @ViewState private var search = ""
    @ViewState private var sort: SortOrder = .size
    @ViewState private var expanded: Set<String> = []

    enum SortOrder: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", age = "Last used"
        var id: String { rawValue }
    }

    private var filtered: [CleanupItem] {
        var list = state.items(in: category)
        if !search.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.subtitle.localizedCaseInsensitiveContains(search) }
        }
        switch sort {
        case .size: list.sort { $0.size > $1.size }
        case .name: list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .age: list.sort { ($0.lastModified ?? .distantFuture) < ($1.lastModified ?? .distantFuture) }
        }
        return list
    }

    var body: some View {
        let items = filtered
        List {
            Section {
                header
                ForEach(state.notes[category] ?? [], id: \.self) { n in
                    Banner(kind: n.kind == .warning ? .warning : .info, text: n.text)
                }
                if category == .appLeftovers || category == .largeFiles {
                    Banner(kind: .info, text: category == .appLeftovers
                           ? "Leftovers are never pre-selected: an app may live outside /Applications, or a command-line tool may use a folder with an app's name."
                           : "Large files are never pre-selected: only you know whether they still matter.")
                }
            }
            .listRowSeparator(.hidden)

            if items.isEmpty {
                emptyState.listRowSeparator(.hidden)
            }

            ForEach(Verdict.allCases, id: \.self) { v in
                let group = items.filter { $0.verdict == v }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { item in
                            ItemRow(item: item, isExpanded: expanded.contains(item.id)) {
                                withAnimation(.snappy(duration: 0.2)) {
                                    if expanded.contains(item.id) { expanded.remove(item.id) } else { expanded.insert(item.id) }
                                }
                            }
                        }
                    } header: {
                        sectionHeader(v, group)
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .searchable(text: $search, placement: .toolbar, prompt: "Filter")
        .navigationTitle(category.title)
        .toolbar {
            ToolbarItem {
                Picker("Sort", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Sort order")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            IconTile(symbol: category.symbol, tint: category.tint, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(category.title).font(.title2.weight(.semibold))
                Text(category.blurb).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                SizeText(bytes: state.bytes(category, .safe) + state.bytes(category, .review))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                if state.running.contains(category) {
                    Text(state.progress[category] ?? "Scanning…").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 260, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var emptyState: some View {
        if state.running.contains(category) {
            HStack { Spacer(); ProgressView("Scanning…"); Spacer() }.padding(40)
        } else if !state.hasScanned {
            ContentUnavailableView {
                Label("Not scanned yet", systemImage: category.symbol)
            } description: {
                Text("Run a scan to see what can be cleaned here.")
            } actions: {
                Button("Scan My Mac") { state.scan() }.buttonStyle(.borderedProminent)
            }
        } else if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            ContentUnavailableView("All clean", systemImage: "sparkles",
                                   description: Text("Nothing worth removing was found in this category."))
        }
    }

    private func sectionHeader(_ v: Verdict, _ group: [CleanupItem]) -> some View {
        HStack {
            Label(v.sectionTitle, systemImage: v.symbol).foregroundStyle(v.color)
            Text("· \(group.count) · \(Format.bytes(group.map(\.size).reduce(0, +)))").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            if v == .safe {
                let allOn = group.allSatisfy { state.selection.contains($0.id) }
                Button(allOn ? "Deselect All" : "Select All") {
                    if allOn { group.forEach { state.selection.remove($0.id) } } else { group.forEach { state.selection.insert($0.id) } }
                }
                .buttonStyle(.link).font(.callout)
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.top, 8)
    }
}

struct ItemRow: View {
    @Environment(AppState.self) private var state
    let item: CleanupItem
    let isExpanded: Bool
    let onExpand: () -> Void

    private var isSelected: Bool { state.selection.contains(item.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle("", isOn: Binding(get: { isSelected }, set: { _ in state.toggle(item) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(item.verdict == .protected || state.phase != .idle)
                    .help(item.verdict == .protected ? "Protected items can't be selected" : "")

                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(item.category.tint)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                .layoutPriority(1)

                Spacer(minLength: 12)

                if let top = item.reasons.first, !isExpanded, item.verdict != .safe {
                    Label(top.text, systemImage: top.tone.symbol)
                        .font(.caption).foregroundStyle(top.tone.color)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: 260, alignment: .trailing)
                }
                VerdictPill(verdict: item.verdict, compact: true)
                Text(item.lastModified.map { Format.age($0) } ?? "")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(width: 92, alignment: .trailing)
                SizeText(bytes: item.size)
                    .frame(width: 78, alignment: .trailing)
                    .fontWeight(.medium)
                Button(action: onExpand) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Why?")
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onExpand)

            if isExpanded { details.padding(.leading, 60) }
        }
        .padding(.vertical, 4)
        .opacity(item.verdict == .protected ? 0.7 : 1)
        .contextMenu {
            if let first = item.targets.first {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(item.targets.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) })
                }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.targets.map(\.path).joined(separator: "\n"), forType: .string)
                }
                Divider()
                Button("Always Ignore \(item.targets.count == 1 ? (first.path as NSString).lastPathComponent : "These Paths")") {
                    state.exclude(item)
                }
            }
        }
    }

    private var icon: String {
        if item.isCommand { return "terminal" }
        if item.targets.count > 1 { return "folder.badge.gearshape" }
        guard let t = item.targets.first else { return "questionmark.folder" }
        return DirectorySizer.isDirectory(t.path) ? "folder" : "doc"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(item.reasons.enumerated()), id: \.offset) { _, r in
                Label {
                    Text(r.text).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: r.tone.symbol).foregroundStyle(r.tone.color)
                }
                .font(.callout)
            }
            if let hint = item.rebuildHint {
                Label("To get it back: \(hint)", systemImage: "arrow.uturn.backward.circle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Group {
                switch item.action {
                case .command(let cmd):
                    Label("Runs: \(cmd.display)", systemImage: "terminal")
                case .files:
                    let direct = state.settings.deleteRegenerableDirectly && item.regenerable && item.verdict == .safe
                    Label(direct ? "Deleted directly (it rebuilds itself)" :
                            "Moved to the Trash: \(item.targets.count) location\(item.targets.count == 1 ? "" : "s")",
                          systemImage: direct ? "bolt" : "trash")
                }
            }
            .font(.caption).foregroundStyle(.tertiary)
            if item.targets.count > 1 {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(item.targets.prefix(8), id: \.path) { t in
                        Text("\(Paths.abbreviate(t.path))  ·  \(Format.bytes(t.size))")
                    }
                    if item.targets.count > 8 { Text("and \(item.targets.count - 8) more…") }
                }
                .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
