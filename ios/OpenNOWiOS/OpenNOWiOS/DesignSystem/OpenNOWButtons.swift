import SwiftUI

/// Touch-mode buttons (§2): primary, secondary, danger and icon circle. Labels can be plain text
/// or a `Label` whose icon is an `OpenNOWIcon`; the style lays the glyph out before the title.
///
/// Every variant is at least 44 pt in both directions, dims to 0.45 when disabled, scales to 0.985
/// when pressed and draws the 2 pt focus ring for keyboard focus.
struct OpenNOWButtonStyle: ButtonStyle {
    enum Kind {
        /// Capsule, 52 high, `face` fill, `faceText` ink, Nunito Black 18.
        case primary
        /// 44 high, `raised` fill, 1 pt `raisedStrong` border, Nunito ExtraBold 16.
        case secondary
        /// `coral` fill and border, `dangerText` ink (§1.1 derived states).
        case danger
        /// 44 circle, `glassStrong`, seam, 18 pt glyph. Give the button an accessibility label.
        case iconCircle
    }

    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        OpenNOWButtonBody(kind: kind, configuration: configuration)
    }
}

extension ButtonStyle where Self == OpenNOWButtonStyle {
    static var openNowPrimary: OpenNOWButtonStyle { OpenNOWButtonStyle(kind: .primary) }
    static var openNowSecondary: OpenNOWButtonStyle { OpenNOWButtonStyle(kind: .secondary) }
    static var openNowDanger: OpenNOWButtonStyle { OpenNOWButtonStyle(kind: .danger) }
    static var openNowIconCircle: OpenNOWButtonStyle { OpenNOWButtonStyle(kind: .iconCircle) }
}

private struct OpenNOWButtonBody: View {
    let kind: OpenNOWButtonStyle.Kind
    let configuration: ButtonStyleConfiguration

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode
    @Environment(\.openNowInteractionPreview) private var preview
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .headline) private var primaryHeight: CGFloat = 52

    private var isPressed: Bool { configuration.isPressed || preview == .pressed }

    var body: some View {
        Group {
            switch kind {
            case .iconCircle:
                configuration.label
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.label)
                    .frame(width: 44, height: 44)
                    .background(theme.glassStrong, in: Circle())
                    .overlay(Circle().strokeBorder(theme.seam, lineWidth: 1))
                    .contentShape(Circle())
                    .openNowInteractive(Circle(), isPressed: configuration.isPressed)
            default:
                configuration.label
                    .labelStyle(OpenNOWButtonLabelStyle())
                    .font(font)
                    .foregroundStyle(foreground)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, kind == .primary ? 24 : 18)
                    .padding(.vertical, 8)
                    .frame(minWidth: 44, minHeight: kind == .primary ? max(52, primaryHeight) : 44)
                    .background(fill, in: Capsule())
                    .overlay(border)
                    .contentShape(Capsule())
                    .openNowInteractive(Capsule(), isPressed: configuration.isPressed, showsHover: kind != .primary)
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var font: Font {
        switch kind {
        case .primary: return OpenNOWFont.nunito(18, .black, relativeTo: .headline)
        default: return Font.openNow.button
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return theme.faceText
        case .danger: return shellMode == .console ? theme.coral : theme.dangerText
        default: return theme.label
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            return isPressed ? theme.face.opacity(0.85) : theme.face
        case .danger:
            let base = shellMode == .console ? 0.12 : 0.08
            return theme.coral.opacity(isPressed ? base * 2 : base)
        default:
            return isPressed ? theme.raisedStrong : theme.raised
        }
    }

    @ViewBuilder
    private var border: some View {
        switch kind {
        case .primary, .iconCircle:
            EmptyView()
        case .secondary:
            Capsule().strokeBorder(theme.raisedStrong, lineWidth: 1)
        case .danger:
            Capsule().strokeBorder(theme.coral.opacity(shellMode == .console ? 0.60 : 0.32),
                                   lineWidth: shellMode == .console ? 1.5 : 1)
        }
    }
}

/// Glyph then title, 8 pt apart. Leaves plain text labels alone.
struct OpenNOWButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
            configuration.title
        }
    }
}
