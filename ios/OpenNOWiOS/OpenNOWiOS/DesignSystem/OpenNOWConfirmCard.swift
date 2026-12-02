import SwiftUI

/// Desktop's `DesktopStreamExitConfirm` card (§8): a danger eyebrow, a page title, the body and
/// two buttons, cancel first. Used by the in-stream End session… confirmation and by the queue's
/// Cancel.
///
/// The two buttons are always the same height, as on desktop: side by side when they fit,
/// stacked and full width when they don't. Give each one an `OpenNOWConfirmButtonLabel`, so the
/// shorter one stretches to match.
struct OpenNOWConfirmCard<Cancel: View, Confirm: View>: View {
    let eyebrow: LocalizedStringKey
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let cancel: Cancel
    let confirm: Confirm

    @Environment(\.openNowTheme) private var theme

    init(eyebrow: LocalizedStringKey, title: LocalizedStringKey, message: LocalizedStringKey,
         @ViewBuilder cancel: () -> Cancel, @ViewBuilder confirm: () -> Confirm) {
        self.eyebrow = eyebrow
        self.title = title
        self.message = message
        self.cancel = cancel()
        self.confirm = confirm()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.glass, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Text(eyebrow)
                .openNowOverline()
                .foregroundStyle(theme.dangerText)
                .accessibilityHidden(true)
            Text(title)
                .font(Font.openNow.pageTitle)
                .tracking(OpenNOWTracking.pageTitle)
                .foregroundStyle(theme.label)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(Font.openNow.body)
                .foregroundStyle(theme.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            // `fixedSize` sizes each group to its tallest button; the labels' unbounded height
            // then stretches the other one to it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    cancel
                    confirm
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    cancel
                    confirm
                }
                .environment(\.openNowConfirmButtonsStacked, true)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 22)
        }
        .padding(28)
        .frame(maxWidth: 520, alignment: .leading)
        .background(theme.shell, in: shape)
        .overlay(shape.strokeBorder(theme.seam, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// A confirmation button's title. Its minimum height is the primary capsule's (52 pt, scaled
/// with Dynamic Type) less the styles' 8 pt vertical padding, and it takes any extra height the
/// card offers, so a primary and a danger button end up the same height. When the card stacks
/// them it also takes the full width, so both line up with the title.
struct OpenNOWConfirmButtonLabel: View {
    let title: LocalizedStringKey

    @Environment(\.openNowConfirmButtonsStacked) private var stacked
    @ScaledMetric(relativeTo: .headline) private var height: CGFloat = 52

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .frame(maxWidth: stacked ? .infinity : nil, minHeight: max(52, height) - 16, maxHeight: .infinity)
    }
}

private struct OpenNOWConfirmButtonsStackedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    /// Set by `OpenNOWConfirmCard` on its stacked buttons.
    var openNowConfirmButtonsStacked: Bool {
        get { self[OpenNOWConfirmButtonsStackedKey.self] }
        set { self[OpenNOWConfirmButtonsStackedKey.self] = newValue }
    }
}
