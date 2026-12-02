import SwiftUI

// MARK: - Wrap layout

/// Lays chips out left to right and wraps them. Rows sit `rowPitch` apart (44 pt by default), so
/// 44 pt hit areas on consecutive rows touch without overlapping; a taller child (large text)
/// makes its own row taller.
///
/// With `uniformColumns`, every child gets the same width: the row fills the width when it all
/// fits, and wrapped rows are balanced the way `DesktopSettingsSegmented.qml` balances them.
struct OpenNOWWrapLayout: Layout {
    var spacing: CGFloat = 8
    var rowPitch: CGFloat = OpenNOWSpacing.hitTarget
    var uniformColumns = false

    /// Frames for children of the given ideal widths, relative to the layout's origin, and the
    /// layout's size. `height(index, width)` measures a child at the width it will get.
    func arrange(
        idealWidths: [CGFloat],
        width proposedWidth: CGFloat?,
        height: (Int, CGFloat) -> CGFloat
    ) -> (frames: [CGRect], size: CGSize) {
        let count = idealWidths.count
        guard count > 0 else { return ([], .zero) }
        let maxWidth = proposedWidth ?? .infinity
        var widths = idealWidths.map { min($0, maxWidth) }

        if uniformColumns, maxWidth.isFinite {
            let widest = idealWidths.max() ?? 0
            // Equal columns, so one row needs room for the widest child in every column; the
            // sum of the ideal widths would let one long label ("Recently Played") truncate.
            let oneRow = widest * CGFloat(count) + spacing * CGFloat(count - 1)
            var columns = count
            if oneRow > maxWidth {
                let fitting = max(1, Int((maxWidth + spacing) / (widest + spacing)))
                let rows = (count + fitting - 1) / fitting
                columns = (count + rows - 1) / rows
            }
            let cell = max(0, (maxWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns))
            widths = Array(repeating: cell, count: count)
        } else if uniformColumns {
            // An ideal size (no width proposed): one row of equal columns, each the widest child,
            // which is what placing at that width then lays out.
            widths = Array(repeating: idealWidths.max() ?? 0, count: count)
        }

        // Break into rows, then give each row the pitch (or its tallest child).
        var rows: [[Int]] = [[]]
        var x: CGFloat = 0
        for index in 0..<count {
            if !rows[rows.count - 1].isEmpty, x + spacing + widths[index] > maxWidth + 0.5 {
                rows.append([])
                x = 0
            }
            x += (rows[rows.count - 1].isEmpty ? 0 : spacing) + widths[index]
            rows[rows.count - 1].append(index)
        }

        var frames = Array(repeating: CGRect.zero, count: count)
        var y: CGFloat = 0
        var usedWidth: CGFloat = 0
        for row in rows {
            let heights = row.map { height($0, widths[$0]) }
            let rowHeight = max(rowPitch, heights.max() ?? 0)
            var x: CGFloat = 0
            for (offset, index) in row.enumerated() {
                let childHeight = heights[offset]
                frames[index] = CGRect(x: x, y: y + (rowHeight - childHeight) / 2, width: widths[index], height: childHeight)
                x += widths[index] + spacing
            }
            usedWidth = max(usedWidth, x - spacing)
            y += rowHeight
        }
        let width = uniformColumns && maxWidth.isFinite ? maxWidth : usedWidth
        return (frames, CGSize(width: width, height: y))
    }

    private func arrange(_ subviews: Subviews, width: CGFloat?) -> (frames: [CGRect], size: CGSize) {
        arrange(idealWidths: subviews.map { $0.sizeThatFits(.unspecified).width }, width: width) { index, width in
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(subviews, width: bounds.width).frames
        for (index, frame) in frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }
}

// MARK: - Chip

/// Filter chip (§2): 40 pt visual, 44 pt hit, radius 11. Optional 16 pt store mark, label in
/// Nunito Bold 14 and a count in Plex Bold 12 `textMuted`. Selected: `raisedStrong` fill with a
/// stronger seam; idle: seam border only.
struct OpenNOWChip: View {
    let title: String
    var count: Int?
    var store: String?
    let isSelected: Bool
    let action: () -> Void

    init(_ title: String, count: Int? = nil, store: String? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.count = count
        self.store = store
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let store {
                    StoreMark(store: store, size: 16)
                }
                Text(title)
                if let count {
                    Text(count, format: .number)
                        .font(OpenNOWFont.mono(12, relativeTo: .caption))
                        .modifier(MutedInk())
                }
            }
        }
        .buttonStyle(OpenNOWChipStyle(isSelected: isSelected))
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MutedInk: ViewModifier {
    @Environment(\.openNowTheme) private var theme
    func body(content: Content) -> some View { content.foregroundStyle(theme.textMuted) }
}

struct OpenNOWChipStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, isSelected: isSelected)
    }

    private struct ChipBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool

        @Environment(\.openNowTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.openNowInteractionPreview) private var preview

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.chip, style: .continuous)
            let pressed = configuration.isPressed || preview == .pressed
            configuration.label
                .font(OpenNOWFont.nunito(14, .bold, relativeTo: .subheadline))
                .foregroundStyle(theme.label)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(isSelected || pressed ? theme.raisedStrong : Color.clear, in: shape)
                .overlay(shape.strokeBorder(isSelected ? theme.seamStrong : theme.seam, lineWidth: 1))
                .openNowInteractive(shape, isPressed: configuration.isPressed)
                .frame(minWidth: 44, minHeight: OpenNOWSpacing.hitTarget)
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.45)
                .openNowChromeText()
        }
    }
}

// MARK: - Live chip

/// Stream drawer's "LIVE" badge: 28 pt capsule, `mint` 12 % fill, 7 pt mint dot, Plex Bold 12.
struct OpenNOWLiveChip: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(theme.mint).frame(width: 7, height: 7)
            Text("LIVE")
                .font(OpenNOWFont.mono(12, relativeTo: .caption))
                .tracking(0.6)
                // Mint text only reads on dark; light (outside the stream) uses the darkened
                // status green.
                .foregroundStyle(colorScheme == .light ? theme.successText : theme.mint)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .background(theme.mint.opacity(0.12), in: Capsule())
        .openNowChromeText()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live")
    }
}

// MARK: - Store marks

/// Maps a store id to its imported mark, like desktop `DesktopTokens.storeKey`.
enum OpenNOWStoreMark {
    static func assetName(for store: String) -> String? {
        // Exact iOS ids first, then desktop's substring rules (`DesktopTokens.storeKey`), so
        // labels such as "Battle.net" or "Ubisoft Connect" resolve as well as ids.
        switch normalizeGameStore(store) {
        case "EGS", "EPIC_GAMES_STORE": return "StoreEpic"
        case "GAME_PASS": return "StoreXbox"
        case "BLIZZARD": return "StoreBattlenet"
        case "EA", "EA_APP", "ORIGIN": return "StoreEa"
        case "NVIDIA": return "StoreNvidia"
        default: break
        }
        let key = store.lowercased()
        if key.contains("steam") { return "StoreSteam" }
        if key.contains("epic") { return "StoreEpic" }
        if key.contains("ubisoft") || key.contains("uplay") { return "StoreUbisoft" }
        if key.contains("battle") { return "StoreBattlenet" }
        if key.contains("xbox") { return "StoreXbox" }
        if key.contains("gog") { return "StoreGog" }
        if key.contains("gaijin") { return "StoreGaijin" }
        return nil
    }

    /// The store's cartridge colour (`Theme.qml`), `other` for anything unknown.
    static func cartridge(for store: String, theme: OpenNOWTheme) -> Color {
        switch assetName(for: store) {
        case "StoreSteam": return theme.cartSteam
        case "StoreEpic": return theme.cartEpic
        case "StoreUbisoft": return theme.cartUbisoft
        case "StoreXbox": return theme.cartXbox
        case "StoreGog": return theme.cartGog
        case "StoreBattlenet": return theme.cartBattlenet
        default: return theme.cartOther
        }
    }
}

/// A store's mark alone, tinted by the current foreground style. Unknown stores get a bag.
struct StoreMark: View {
    let store: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let asset = OpenNOWStoreMark.assetName(for: store) {
                Image(asset).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: "bag.fill").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
