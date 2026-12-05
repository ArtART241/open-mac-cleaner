import CleanerCore
import SwiftUI

extension ItemCategory {
    var tint: Color {
        switch self {
        case .devArtifacts: .blue
        case .toolCaches: .indigo
        case .docker: .teal
        case .systemJunk: .mint
        case .appLeftovers: .pink
        case .largeFiles: .purple
        }
    }
}

extension Verdict {
    var color: Color {
        switch self {
        case .safe: .green
        case .review: .orange
        case .protected: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.circle.fill"
        case .review: "exclamationmark.triangle.fill"
        case .protected: "lock.fill"
        }
    }

    var sectionTitle: String {
        switch self {
        case .safe: "Safe to remove"
        case .review: "Needs your review"
        case .protected: "Protected (never removed)"
        }
    }
}

extension Reason.Tone {
    var symbol: String {
        switch self {
        case .ok: "checkmark.circle"
        case .info: "info.circle"
        case .caution: "exclamationmark.triangle"
        case .block: "lock"
        }
    }

    var color: Color {
        switch self {
        case .ok: .green
        case .info: .secondary
        case .caution: .orange
        case .block: .red
        }
    }
}

/// Coloured rounded square with a symbol, like System Settings.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

struct VerdictPill: View {
    let verdict: Verdict
    var compact = false

    var body: some View {
        Label(compact ? "" : verdict.label, systemImage: verdict.symbol)
            .labelStyle(PillLabelStyle(compact: compact))
            .foregroundStyle(verdict.color)
            .accessibilityLabel(verdict.label)
    }
}

private struct PillLabelStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            if !compact { configuration.title }
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, compact ? 5 : 8)
        .padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }
}

struct SizeText: View {
    let bytes: Int64
    var body: some View {
        Text(Format.bytes(bytes)).monospacedDigit()
    }
}

/// A rounded card background used on the overview.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct Banner: View {
    enum Kind { case info, warning, success }
    let kind: Kind
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    var secondaryTitle: String?
    var secondary: (() -> Void)?

    private var symbol: String {
        switch kind {
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .success: "checkmark.circle.fill"
        }
    }

    private var tint: Color {
        switch kind {
        case .info: .blue
        case .warning: .orange
        case .success: .green
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let secondaryTitle, let secondary { Button(secondaryTitle, action: secondary) }
            if let actionTitle, let action { Button(actionTitle, action: action).buttonStyle(.borderedProminent).tint(tint) }
        }
        .padding(12)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }
}

/// In the macOS 27 SDK `@State` resolves to a compiler macro whose plugin ships only with Xcode,
/// not with the Command Line Tools. This alias reaches the underlying property wrapper directly,
/// so the app builds with either toolchain and behaves identically.
typealias ViewState<Value> = SwiftUI.State<Value>
