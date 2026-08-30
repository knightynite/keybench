import SwiftUI

/// Typography. Colour lives in `Palette`, which is theme-dependent; these are not.
public enum Theme {
    public static let mono = Font.system(size: 26, weight: .regular, design: .monospaced)
    public static let monoSmall = Font.system(size: 13, design: .monospaced)
    public static let statValue = Font.system(size: 34, weight: .semibold, design: .rounded)
    public static let statLabel = Font.system(size: 11, weight: .medium)
}

/// Wrapping layout for the prompt text. `LazyVGrid` cannot do ragged word wrapping,
/// and a fixed grid would break words across cells.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    public init(spacing: CGFloat = 10, lineSpacing: CGFloat = 12) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                             cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }

        // SwiftUI probes a layout with a nil proposal ("what is your ideal size?") and
        // with .infinity ("you may be as wide as you like"). Neither is an actual
        // available width. Treating them as one is what the previous version did, and it
        // reported the sum of every word on a single line, roughly 6000pt. An enclosing
        // NavigationSplitView sized its detail column to that and the layout collapsed.
        //
        // The honest answer for a flow layout with no width to work with is its minimum:
        // the widest single item, which is the narrowest column it can wrap into.
        guard let available = proposal.width, available > 0, available < .infinity else {
            return CGSize(width: sizes.map(\.width).max() ?? 0,
                          height: sizes.map(\.height).max() ?? 0)
        }

        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > available {
                x = 0; y += lineHeight + lineSpacing; lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: available, height: y + lineHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                              subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += lineHeight + lineSpacing; lineHeight = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

public struct StatTile: View {
    let value: String
    let label: String
    var tint: Color = .primary
    var detail: String?

    public init(value: String, label: String, tint: Color = .primary, detail: String? = nil) {
        self.value = value; self.label = label; self.tint = tint; self.detail = detail
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(Theme.statLabel)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.statValue)
                .foregroundStyle(tint)
                .monospacedDigit()
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
