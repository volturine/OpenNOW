import SwiftUI

// MARK: - Profile summary

/// The signed-in account as the chrome shows it: display name, its initial and the membership
/// tier. Prefers the saved account that matches the signed-in user, as Settings' account card
/// does, and the live subscription tier over the one cached at sign-in (`DesktopSidebar.qml`).
struct OpenNOWProfileSummary: Equatable {
    let name: String
    let tier: String?

    var initial: String {
        name.first.map { String($0).uppercased() } ?? "?"
    }

    var accessibilityLabel: String {
        tier.map { "Account, \(name), \($0)" } ?? "Account, \(name)"
    }

    init(name: String, tier: String?) {
        self.name = name
        self.tier = tier
    }

    @MainActor
    init(store: OpenNOWStore) {
        let saved = store.savedAccounts.first { $0.userId == store.user?.userId }
        let name = [saved?.displayName, store.user?.displayName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        self.name = name ?? (store.user == nil ? "Guest" : "NVIDIA Account")
        let tier = [store.subscription?.membershipTier, saved?.membershipTier, store.user?.membershipTier]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        self.tier = tier?.uppercased()
    }
}

// MARK: - Avatar and tier badge

/// `violet` disc with a `label` 70 % ring and a Nunito Black initial.
struct OpenNOWAvatar: View {
    let initial: String
    var size: CGFloat = 30
    var ringWidth: CGFloat = 2

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Text(initial)
            .font(OpenNOWFont.nunito(size * 0.43, .black, relativeTo: .footnote))
            .dynamicTypeSize(.large)
            // Dark ink on violet in both appearances; white on #A78BFA is under 3:1.
            .foregroundStyle(theme.dark.faceText.color)
            .frame(width: size, height: size)
            .background(theme.violet, in: Circle())
            .overlay(Circle().strokeBorder(theme.label.opacity(0.7), lineWidth: ringWidth))
            .accessibilityHidden(true)
    }
}

/// Capsule 20, `violet` 18 %, Plex Bold 10 capitals.
struct OpenNOWTierBadge: View {
    let tier: String

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Text(tier)
            .font(OpenNOWFont.mono(10, relativeTo: .caption2))
            .tracking(0.8)
            // The light violet only reads on dark; light appearance uses the darker accent violet.
            .foregroundStyle(ThemeAccent.violet.color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 20)
            .background(theme.violet.opacity(0.18), in: Capsule())
    }
}

// MARK: - Profile chip

/// Header account chip (§2): `glassStrong` capsule, 40 pt visual and 44 pt hit, the avatar,
/// the name on regular width only, and the tier badge. Opens Settings › Account.
struct OpenNOWProfileChip: View {
    let summary: OpenNOWProfileSummary
    var showsName: Bool
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                OpenNOWAvatar(initial: summary.initial)
                if showsName {
                    Text(summary.name)
                        .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                }
                if let tier = summary.tier {
                    OpenNOWTierBadge(tier: tier)
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, summary.tier == nil && !showsName ? 5 : 10)
            .frame(minHeight: 40)
            .background(theme.glassStrong, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.seam, lineWidth: 1))
            .frame(minWidth: 44, minHeight: OpenNOWSpacing.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenNOWPressScaleStyle())
        .openNowChromeText()
        .accessibilityLabel(summary.accessibilityLabel)
        .accessibilityHint("Opens account settings")
    }
}

// MARK: - Root header chips

/// The trailing chips every root page carries (§4.4): the session chip when a session exists,
/// then the profile chip. The name shows only on regular width. Home leaves the session chip out
/// because its strip already shows the session.
struct OpenNOWRootHeaderChips: View {
    var showsSessionChip = true

    @EnvironmentObject private var store: OpenNOWStore
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if showsSessionChip {
            OpenNOWSessionChip()
        }
        OpenNOWProfileChip(summary: OpenNOWProfileSummary(store: store),
                           showsName: horizontalSizeClass == .regular) {
            store.pendingSettingsRoute = .account
        }
    }
}

extension View {
    /// `openNowPageHeader` with the session and profile chips after any page-specific items.
    /// `navigationTitle` overrides the UIKit title when it should differ from the shown one.
    func openNowRootPageHeader<Leading: View>(
        _ title: String,
        subtitle: String? = nil,
        compactSubtitle: String? = nil,
        navigationTitle: String? = nil,
        showsSessionChip: Bool = true,
        @ViewBuilder actions: @escaping () -> Leading
    ) -> some View {
        openNowPageHeader(title, subtitle: subtitle, compactSubtitle: compactSubtitle, navigationTitle: navigationTitle) {
            actions()
            OpenNOWRootHeaderChips(showsSessionChip: showsSessionChip)
        }
    }

    func openNowRootPageHeader(_ title: String, subtitle: String? = nil, compactSubtitle: String? = nil,
                               navigationTitle: String? = nil, showsSessionChip: Bool = true) -> some View {
        openNowRootPageHeader(title, subtitle: subtitle, compactSubtitle: compactSubtitle, navigationTitle: navigationTitle,
                              showsSessionChip: showsSessionChip) { EmptyView() }
    }
}
