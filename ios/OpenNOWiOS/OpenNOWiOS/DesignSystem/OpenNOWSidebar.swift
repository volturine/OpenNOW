import SwiftUI

/// The iPad sidebar (§4.5), styled after `DesktopSidebar.qml`: `shell` fill with a `seamSoft`
/// trailing edge, the brand lockup above the list, the four destinations, and a dock with the
/// running session's card, the profile row and the Console mode switch.
///
/// The destinations stay a selectable `List`, so UIKit still has a sidebar collection view whose
/// first section holds exactly the four rows; the lockup and dock are insets, not rows.
struct OpenNOWSidebar: View {
    @Binding var selection: OpenNOWTab
    let session: SessionStatusSummary?
    let onOpenAccount: () -> Void
    /// Hides the sidebar (desktop's collapse); the system toggle brings it back.
    let onCollapse: () -> Void
    /// The dock's Console mode switch (§4.5); nil hides it.
    var onConsoleMode: (() -> Void)? = nil

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme

    var body: some View {
        // iOS sidebars take an optional selection; a nil write (deselect) is ignored so the
        // detail column can never end up showing nothing.
        List(selection: Binding<OpenNOWTab?>(
            get: { selection },
            set: { newValue in if let newValue { selection = newValue } }
        )) {
            Section {
                ForEach(OpenNOWTab.allCases) { tab in
                    OpenNOWSidebarRow(tab: tab, isSelected: tab == selection,
                                      session: tab == .home ? session : nil)
                        .tag(tab)
                        .listRowInsets(EdgeInsets(top: 1.5, leading: 14, bottom: 1.5, trailing: 14))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 44)
        .safeAreaInset(edge: .top, spacing: 8) {
            OpenNOWSidebarBrand(onCollapse: onCollapse)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            OpenNOWSidebarDock(session: session, onOpenAccount: onOpenAccount, onConsoleMode: onConsoleMode)
        }
        .background(theme.shell.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle().fill(theme.seamSoft).frame(width: 1).ignoresSafeArea()
        }
        .navigationTitle("OpenNOW")
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Mark 22 + "OpenNOW" in Nunito Black 17.
private struct OpenNOWSidebarBrand: View {
    let onCollapse: () -> Void

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                BrandLogoView(size: 22)
                Text("OpenNOW")
                    .font(OpenNOWFont.nunito(17, .black, relativeTo: .headline))
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: onCollapse) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenNOWSidebarDockRowStyle())
            .accessibilityLabel("Hide Sidebar")
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.top, 8)
        .openNowChromeText()
    }
}

/// 44 pt row, radius 10, 18 pt Lucide glyph, Nunito 14 (ExtraBold `label` when selected,
/// SemiBold `textMuted` otherwise). Selected rows fill with `raisedStrong` and carry a 4 × 16
/// `focus` marker 10 pt from the trailing edge; hover is `raised`.
private struct OpenNOWSidebarRow: View {
    let tab: OpenNOWTab
    let isSelected: Bool
    let session: SessionStatusSummary?

    @Environment(\.openNowTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous)
        HStack(spacing: 17) {
            OpenNOWIcon(tab.glyph, size: 18)
                .foregroundStyle(isSelected ? theme.label : theme.textMuted)
                .overlay(alignment: .topTrailing) {
                    if let session {
                        OpenNOWSessionStatusDot(tone: session.tone, spinsWhileChecking: false)
                            .padding(1.5)
                            .background(theme.shell, in: Circle())
                            .offset(x: 4, y: -3)
                    }
                }
            Text(tab.title)
                .font(OpenNOWFont.nunito(14, isSelected ? .extraBold : .semiBold, relativeTo: .subheadline))
                .foregroundStyle(isSelected ? theme.label : theme.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
            if isSelected {
                Capsule().fill(theme.focus).frame(width: 4, height: 16)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(isSelected ? theme.raisedStrong : isHovering ? theme.raised : Color.clear, in: shape)
        .contentShape(shape)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.title)
        .accessibilityValue(session?.homeAccessibilityValue ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The running session's mini card (art, title, short status, Rejoin), the profile row and the
/// Console mode switch.
private struct OpenNOWSidebarDock: View {
    let session: SessionStatusSummary?
    let onOpenAccount: () -> Void
    let onConsoleMode: (() -> Void)?

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.openNowTheme) private var theme
    @State private var pendingEnd: SessionEndTarget?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(theme.seamSoft).frame(height: 1)
                .padding(.bottom, 4)
            if let session {
                sessionCard(session)
            }
            profileRow
            if let onConsoleMode {
                consoleModeRow(onConsoleMode)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .background(theme.shell)
    }

    private func sessionCard(_ session: SessionStatusSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Group {
                    if let game = session.game {
                        GameArtworkView(game: game, iconSize: 16)
                    } else {
                        theme.raised
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title)
                        .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        OpenNOWSessionStatusDot(tone: session.tone)
                        Text(session.shortLabel)
                            .font(OpenNOWFont.mono(11, relativeTo: .caption2))
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(session.title), \(session.longSubtitle)")
            }
            Button {
                Haptics.light()
                store.jumpBackToSession()
            } label: {
                Text("Rejoin").frame(maxWidth: .infinity)
            }
            .buttonStyle(.openNowSecondary)
            .disabled(store.isLaunchingSession || store.isEndingSession || session.isChecking)
            .accessibilityHint("Returns to \(session.title)")
        }
        .padding(10)
        .openNowGlass(radius: OpenNOWRadius.panel)
        .contextMenu {
            if let active = store.activeSession {
                Button(role: .destructive) {
                    pendingEnd = .current(active)
                } label: {
                    Label("End Session…", systemImage: "stop.circle")
                }
            }
        }
        .openNowSessionEndConfirmation($pendingEnd)
    }

    /// The sidebar shows only in touch mode, so the switch is off; turning it on enters console
    /// mode, whose pill has the way back.
    private func consoleModeRow(_ enter: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { false }, set: { if $0 { enter() } })) {
            HStack(spacing: 10) {
                OpenNOWIcon(.gamepad, size: 18)
                    .foregroundStyle(theme.textMuted)
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
                Text("Console mode")
                    .font(OpenNOWFont.nunito(13, .bold, relativeTo: .footnote))
                    .foregroundStyle(theme.label)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(OpenNOWToggleStyle())
        .padding(.trailing, 6)
        .frame(minHeight: 48)
        .accessibilityHint("Switches to the controller layout")
    }

    private var profileRow: some View {
        let profile = OpenNOWProfileSummary(store: store)
        return Button(action: onOpenAccount) {
            HStack(spacing: 12) {
                OpenNOWAvatar(initial: profile.initial, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(OpenNOWFont.nunito(13, .bold, relativeTo: .footnote))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                    if let tier = profile.tier {
                        Text(tier)
                            .font(OpenNOWFont.mono(10, relativeTo: .caption2))
                            .tracking(0.36)
                            .foregroundStyle(theme.textMuted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textMuted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(OpenNOWSidebarDockRowStyle())
        .accessibilityLabel(profile.accessibilityLabel)
        .accessibilityHint("Opens account settings")
    }
}

private struct OpenNOWSidebarDockRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .openNowInteractive(RoundedRectangle(cornerRadius: 11, style: .continuous), isPressed: configuration.isPressed)
    }
}
