import SwiftUI

/// The theme pack choice (§6.5 Appearance, onboarding): one `OpenNOWThemePackTile` per row of
/// `ThemePack.all`, two columns on compact width, four on regular, one at accessibility sizes.
/// An unknown stored id shows the fallback pack as chosen, which is what the theme draws.
struct OpenNOWThemePackPicker: View {
    @Binding var selection: String

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : horizontalSizeClass == .regular ? 4 : 2
        let packs = ThemePack.all
        let chosen = ThemePack.pack(id: selection).id
        // Not lazy: console focus needs every tile laid out, scrolled into view or not.
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(stride(from: 0, to: packs.count, by: columns)), id: \.self) { start in
                let row = packs[start..<min(start + columns, packs.count)]
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row) { pack in
                        OpenNOWThemePackTile(pack: pack, isSelected: pack.id == chosen) {
                            selection = pack.id
                        }
                    }
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
                // Tiles in a row share the tallest one's height.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
    }
}

/// A theme pack as a choice tile: a swatch of the pack's shell and accent as the current
/// appearance draws them, the name, desktop's caps detail ("SKY GLASS") and the category.
/// Same surface as `OpenNOWChoiceTile`: selected is `focus` with `focusText` (`face` in console
/// mode), and in console Settings each tile is a D-pad stop.
struct OpenNOWThemePackTile: View {
    let pack: ThemePack
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowShellMode) private var shellMode

    private var selectedInk: Color { shellMode == .console ? theme.faceText : theme.focusText }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                OpenNOWThemePackSwatch(pack: pack)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name)
                        .font(OpenNOWFont.nunito(14, .extraBold, relativeTo: .subheadline))
                        .foregroundStyle(isSelected ? selectedInk : theme.label)
                    Text(pack.detail)
                        .openNowOverline(11, lineLimit: nil)
                    Text(pack.category)
                        .font(.openNow.caption)
                }
                .foregroundStyle(isSelected ? selectedInk : theme.textMuted)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(OpenNOWChoiceTile.ChoiceTileStyle(isSelected: isSelected))
        .consoleSettingsItem(radius: OpenNOWRadius.tile, onActivate: action)
        .accessibilityLabel("\(pack.name), \(pack.category), \(pack.detail.capitalized)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A small picture of a pack: its shell with an accent dot, a bar and an accent pill, drawn for
/// the appearance in effect (a Light pack uses its dark shell in dark appearance, as `Theme.qml`).
struct OpenNOWThemePackSwatch: View {
    let pack: ThemePack

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let light = colorScheme == .light
        let accent = pack.accent(light: light).color
        let ink = light ? OpenNOWThemeColor.ink : OpenNOWThemeColor.white
        let shape = RoundedRectangle(cornerRadius: OpenNOWRadius.sm, style: .continuous)
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 14, height: 14)
            Capsule()
                .fill(ink.opacity(0.14).color)
                .frame(maxWidth: .infinity, maxHeight: 8)
            Capsule()
                .fill(accent)
                .frame(width: 18, height: 8)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34)
        .background(pack.shell(light: light).color, in: shape)
        .overlay(shape.strokeBorder(ink.opacity(0.14).color, lineWidth: 1))
        .accessibilityHidden(true)
    }
}
