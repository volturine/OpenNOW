import SwiftUI

// MARK: - Icon square

/// 40 pt square (at most 48 pt with Dynamic Type), radius 12 (§2). Touch mode is neutral: `raised` with a `label` glyph, or
/// `focus` with `focusText` when selected (`DesktopSettingsScreen.qml:535-536`). The coloured
/// console variant arrives with console mode.
struct OpenNOWIconSquare: View {
    let systemImage: String
    var isSelected = false

    @Environment(\.openNowTheme) private var theme
    /// Never below 40 pt; grows a little with Dynamic Type but stops at 48 pt, so at accessibility
    /// sizes the row's title and summary keep their width. The glyph keeps its 18 / 40 share.
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 40
    private var side: CGFloat { min(max(scaledSide, 40), 48) }

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: side * 0.45, weight: .medium))
            .foregroundStyle(isSelected ? theme.focusText : theme.label)
            .frame(width: side, height: side)
            .background(isSelected ? theme.focus : theme.raised,
                        in: RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - List row

/// Navigation row (§2): at least 64 pt, radius 16, a leading icon square, title and summary,
/// and a trailing chevron or value. Transparent at rest so it sits inside a glass panel;
/// pressed and hovered rows fill with `raised`, selected rows with `raisedStrong`.
struct OpenNOWListRow: View {
    enum Accessory: Equatable {
        case none
        case chevron
        case value(String)
    }

    let title: String
    var summary: String?
    var systemImage: String?
    var accessory: Accessory = .chevron
    var isSelected = false
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let systemImage {
                    OpenNOWIconSquare(systemImage: systemImage, isSelected: isSelected)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.openNow.rowTitle)
                        .foregroundStyle(theme.label)
                    if let summary {
                        Text(summary)
                            .font(.openNow.caption)
                            .foregroundStyle(theme.textMuted)
                            // Two lines, except at accessibility sizes, where it would cut mid-word.
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                switch accessory {
                case .none:
                    EmptyView()
                case .chevron:
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.textMuted)
                        .accessibilityHidden(true)
                case .value(let value):
                    Text(value)
                        .font(.openNow.monoValue)
                        .foregroundStyle(theme.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, OpenNOWSpacing.rowInsetH(horizontalSizeClass) - 4)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        }
        .buttonStyle(ListRowStyle(isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private struct ListRowStyle: ButtonStyle {
        let isSelected: Bool

        func makeBody(configuration: Configuration) -> some View {
            ListRowBody(configuration: configuration, isSelected: isSelected)
        }
    }

    private struct ListRowBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool

        @Environment(\.openNowTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.openNowInteractionPreview) private var preview

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.card, style: .continuous)
            let pressed = configuration.isPressed || preview == .pressed
            configuration.label
                .background(isSelected ? theme.raisedStrong : pressed ? theme.raised : Color.clear, in: shape)
                .contentShape(shape)
                .openNowInteractive(shape, isPressed: configuration.isPressed, showsHover: !isSelected)
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

// MARK: - Empty state

/// Empty or unavailable content (§2): an optional symbol, a Nunito Black 24 title, a
/// `textMuted` body and optional actions (usually one primary button). Mirrors
/// `OpenNOWUnavailableView`'s shape so that view can be restyled onto it.
struct OpenNOWEmptyState<Description: View, Actions: View>: View {
    let title: String
    var systemImage: String?
    let description: Description
    let actions: Actions

    @Environment(\.openNowTheme) private var theme

    init(_ title: String, systemImage: String? = nil,
         @ViewBuilder description: () -> Description,
         @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.description = description()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(OpenNOWFont.nunito(24, .black, relativeTo: .title2))
                .tracking(OpenNOWTracking.sheetTitle)
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            description
                .font(.openNow.body)
                .foregroundStyle(theme.textMuted)
            actions
                .padding(.top, 6)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
    }
}

extension OpenNOWEmptyState where Description == Text, Actions == AnyView {
    /// Title, message and an optional primary button.
    init(_ title: String, systemImage: String? = nil, message: String,
         actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let button: AnyView
        if let actionTitle, let action {
            button = AnyView(Button(actionTitle, action: action).buttonStyle(.openNowPrimary))
        } else {
            button = AnyView(EmptyView())
        }
        self.init(title, systemImage: systemImage) {
            Text(message)
        } actions: {
            button
        }
    }
}
