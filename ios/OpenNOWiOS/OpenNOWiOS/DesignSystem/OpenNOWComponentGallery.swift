#if DEBUG
import SwiftUI

/// `--opennow-components-preview`: every touch component in every state, for review and
/// screenshots. Pressed, focused and hovered states are pinned with `openNowInteractionPreview`.
struct OpenNOWComponentGallery: View {
    @Environment(\.openNowTheme) private var theme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var search = ""
    @State private var filledSearch = "Cyber"
    @State private var selectedStore = "all"
    @State private var toggleOn = true
    @State private var toggleOff = false
    @State private var frameRate = 60
    @State private var codec = "auto"
    @State private var bitrate = 75.0
    @State private var resolution = "1080p"
    @State private var language = "English"
    @State private var dlss = "ingame"
    @State private var consoleToggle = true
    @State private var consoleSegment = 60
    @State private var sideSheetOpen = false

    private enum PinnedState: CaseIterable, Identifiable {
        case idle, pressed, focused, hovered, disabled

        var id: Self { self }
        var label: String { String(describing: self) }
        var preview: OpenNOWInteractionPreview? {
            switch self {
            case .pressed: return .pressed
            case .focused: return .focused
            case .hovered: return .hovered
            case .idle, .disabled: return nil
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    surfaces
                    buttons
                    chips
                    searchFields
                    settingsControls
                    rows
                    emptyState
                    marks
                    console
                }
                .padding(.horizontal, OpenNOWSpacing.gutter(horizontalSizeClass))
                .padding(.vertical, 20)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background { OpenNOWScreenBackground(style: .solid) }
            .openNowSideSheet(isPresented: $sideSheetOpen) {
                VStack(alignment: .leading, spacing: 16) {
                    OpenNOWSideSheetHeader(eyebrow: "Home", title: "Edit Home tile", subtitle: "Aimlabs · Home position 1")
                    OpenNOWListRow(title: "Move tile", summary: "Pick it up, then use the D-pad to place it",
                                   consoleFocus: .focused) {}
                    OpenNOWListRow(title: "Square tile", accessory: .value("Current size")) {}
                    OpenNOWListRow(title: "Remove from favourites", summary: "On every device with your account") {
                        sideSheetOpen = false
                    }
                }
                .environment(\.openNowShellMode, .console)
            }
            .openNowPageHeader("Components", subtitle: "Design system") {
                Button {} label: { Label("Search", image: OpenNOWGlyph.search.rawValue) }
                    .buttonStyle(.openNowIconCircle)
            }
        }
    }

    // MARK: Sections

    private var surfaces: some View {
        section("Surfaces") {
            HStack(spacing: 12) {
                OpenNOWGlassPanel(padding: 16) { caption("Glass") }
                OpenNOWGlassPanel(strong: true, padding: 16) { caption("Glass strong") }
            }
            OpenNOWWrapLayout(spacing: 12) {
                ForEach(AppBackgroundStyle.allCases) { style in
                    VStack(alignment: .leading, spacing: 6) {
                        OpenNOWScreenBackground(style: style, tint: style == .art ? Color(hex: 0x15253A) : nil)
                            .frame(width: 150, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: OpenNOWRadius.tile, style: .continuous)
                                .strokeBorder(theme.seam, lineWidth: 1))
                        caption(style.label)
                    }
                }
            }
        }
    }

    private var buttons: some View {
        section("Buttons") {
            states { _ in
                Button {} label: { Label("Play", image: OpenNOWGlyph.play.rawValue) }
                    .buttonStyle(.openNowPrimary)
            }
            states { _ in
                Button("Details") {}.buttonStyle(.openNowSecondary)
            }
            states { _ in
                Button("End session…") {}.buttonStyle(.openNowDanger)
            }
            states { _ in
                Button {} label: { Label("Add to favourites", image: OpenNOWGlyph.star.rawValue) }
                    .buttonStyle(.openNowIconCircle)
            }
        }
    }

    private var chips: some View {
        section("Chips") {
            OpenNOWWrapLayout {
                OpenNOWChip("All", count: 18, isSelected: selectedStore == "all") { selectedStore = "all" }
                ForEach(["Steam", "Epic", "Xbox", "Ubisoft", "GOG", "Battle.net", "EA"], id: \.self) { store in
                    OpenNOWChip(store, count: store.count, store: store, isSelected: selectedStore == store) {
                        selectedStore = store
                    }
                }
            }
            states { state in
                OpenNOWChip("Favourites", count: 4, isSelected: false) {}
            }
        }
    }

    private var searchFields: some View {
        section("Search") {
            OpenNOWSearchField(text: $search, prompt: "Search your library", onFilter: {})
            OpenNOWSearchField(text: $filledSearch, prompt: "Search your library", isFilterActive: true, onFilter: {})
            labelled("focused") {
                OpenNOWSearchField(text: $search, prompt: "Search settings")
                    .environment(\.openNowInteractionPreview, .focused)
            }
            labelled("disabled") {
                OpenNOWSearchField(text: $search, prompt: "Search games", onFilter: {}).disabled(true)
            }
        }
    }

    private var settingsControls: some View {
        section("Settings controls") {
            OpenNOWSectionHeader("Stream quality")
            OpenNOWGlassPanel {
                VStack(spacing: 0) {
                    LabeledContent {
                        OpenNOWStepper(selection: $resolution, options: ["720p", "1080p", "1440p", "4K"].map {
                            OpenNOWOption(value: $0, label: $0, isEnabled: $0 != "4K")
                        }, accessibilityLabel: "Resolution")
                    } label: {
                        OpenNOWSettingLabel("Resolution", description: "1920×1080")
                    }
                    OpenNOWRowDivider()
                    LabeledContent {
                        OpenNOWSegmented(selection: $frameRate, options: [30, 60, 90, 120, 144, 165, 240, 360].map {
                            OpenNOWOption(value: $0, label: "\($0)", isEnabled: $0 <= 120)
                        }, accessibilityLabel: "Frame rate")
                    } label: {
                        OpenNOWSettingLabel("Frame rate", description: "Rates above 120 need Ultimate")
                    }
                    OpenNOWRowDivider()
                    LabeledContent {
                        OpenNOWSlider(value: $bitrate, steps: [15, 25, 35, 50, 75, 100], accessibilityLabel: "Bitrate") {
                            "\(Int($0)) Mbps"
                        }
                    } label: {
                        OpenNOWSettingLabel("Bitrate", description: "Maximum requested bitrate")
                    }
                    OpenNOWRowDivider()
                    LabeledContent {
                        OpenNOWSegmented(selection: $codec, options: [
                            OpenNOWOption(value: "auto", label: "Auto"), OpenNOWOption(value: "av1", label: "AV1"),
                            OpenNOWOption(value: "h265", label: "H.265"), OpenNOWOption(value: "h264", label: "H.264")
                        ], accessibilityLabel: "Codec")
                    } label: {
                        OpenNOWSettingLabel("Codec", description: "Auto prefers AV1, then H.265, then H.264")
                    }
                    OpenNOWRowDivider()
                    LabeledContent {
                        Toggle("Stay awake", isOn: $toggleOn)
                    } label: {
                        OpenNOWSettingLabel("Stay awake", description: "Keeps the screen on while streaming")
                    }
                    .labeledContentStyle(OpenNOWSettingsRowStyle(trailingOnCompact: true))
                    OpenNOWRowDivider()
                    LabeledContent {
                        Toggle("Stats", isOn: $toggleOff)
                    } label: {
                        OpenNOWSettingLabel("Stats overlay")
                    }
                    .labeledContentStyle(OpenNOWSettingsRowStyle(trailingOnCompact: true))
                    OpenNOWRowDivider()
                    LabeledContent {
                        Toggle("HDR", isOn: .constant(false)).disabled(true)
                    } label: {
                        OpenNOWSettingLabel("HDR", description: "Not available on this display")
                    }
                    .labeledContentStyle(OpenNOWSettingsRowStyle(trailingOnCompact: true))
                    OpenNOWRowDivider()
                    LabeledContent {
                        OpenNOWValuePill(value: language, accessibilityLabel: "Language") {
                            Picker("Language", selection: $language) {
                                ForEach(["English", "Deutsch", "Français"], id: \.self) { Text($0).tag($0) }
                            }
                        }
                    } label: {
                        OpenNOWSettingLabel("Keyboard layout")
                    }
                    .labeledContentStyle(OpenNOWSettingsRowStyle(trailingOnCompact: true))
                }
                .labeledContentStyle(OpenNOWSettingsRowStyle())
                .toggleStyle(.openNowSwitchOnly)
            }
            OpenNOWSectionHeader("Choice tiles")
            OpenNOWWrapLayout(spacing: 8, uniformColumns: true) {
                OpenNOWChoiceTile(title: "In-game", detail: "Each game's own DLSS", systemImage: "display",
                                  isSelected: dlss == "ingame") { dlss = "ingame" }
                OpenNOWChoiceTile(title: "Sharpest", detail: "Super Resolution", systemImage: "photo",
                                  isSelected: dlss == "sharp") { dlss = "sharp" }
                OpenNOWChoiceTile(title: "Balanced", detail: "Frame Generation", systemImage: "star",
                                  isSelected: dlss == "balanced") { dlss = "balanced" }
            }
            states { _ in
                OpenNOWChoiceTile(title: "Tile", detail: "Detail", isSelected: false) {}
                    .frame(width: 140)
            }
        }
    }

    private var rows: some View {
        section("Icon squares and rows") {
            HStack(spacing: 12) {
                OpenNOWIconSquare(systemImage: "display")
                OpenNOWIconSquare(systemImage: "display", isSelected: true)
                OpenNOWIconSquare(systemImage: "gamecontroller")
                OpenNOWIconSquare(systemImage: "paintpalette")
            }
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, padding: 4) {
                VStack(spacing: 0) {
                    OpenNOWListRow(title: "Stream", summary: "Quality, codec, bitrate", systemImage: "display") {}
                    OpenNOWListRow(title: "Input", summary: "Controllers, touch, mouse", systemImage: "gamecontroller",
                                   isSelected: true) {}
                    OpenNOWListRow(title: "Region", summary: "Where sessions start", systemImage: "globe",
                                   accessory: .value("Auto")) {}
                    OpenNOWListRow(title: "Interface", summary: "Theme, accent", systemImage: "paintpalette") {}
                        .environment(\.openNowInteractionPreview, .pressed)
                    OpenNOWListRow(title: "Advanced", summary: "Network, diagnostics", systemImage: "slider.horizontal.3") {}
                        .disabled(true)
                }
            }
        }
    }

    private var emptyState: some View {
        section("Empty state") {
            OpenNOWGlassPanel(radius: OpenNOWRadius.card) {
                OpenNOWEmptyState("No games yet", systemImage: "books.vertical",
                                  message: "Connect a store to see the games you own.",
                                  actionTitle: "Connect a store") {}
            }
        }
    }

    private var marks: some View {
        section("Live chip, store marks, glyphs") {
            OpenNOWLiveChip()
            OpenNOWWrapLayout(spacing: 12) {
                ForEach(["STEAM", "EPIC", "XBOX", "UBISOFT", "GOG", "BATTLENET", "EA", "GAIJIN", "NVIDIA", "UNKNOWN"],
                        id: \.self) { store in
                    StoreGlyph(store: store).frame(width: 28, height: 28)
                }
            }
            OpenNOWWrapLayout(spacing: 12) {
                ForEach(OpenNOWGlyph.allCases, id: \.self) { glyph in
                    OpenNOWIcon(glyph, size: 22)
                        .foregroundStyle(theme.label)
                        .frame(width: 44, height: 44)
                        .background(theme.raised, in: RoundedRectangle(cornerRadius: OpenNOWRadius.control))
                }
            }
        }
    }

    private var console: some View {
        let games = OpenNOWStore.debugStorePreviewGames
        return section("Console") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    labelled("idle") { OpenNOWGameTile(kind: .game(games[1])) {} }
                    labelled("focused") { OpenNOWGameTile(kind: .game(games[0]), focus: .focused) {} }
                    labelled("parked") { OpenNOWGameTile(kind: .game(games[2]), focus: .parked) {} }
                    labelled("wide") { OpenNOWGameTile(kind: .game(games[3]), size: .wide) {} }
                    labelled("add") { OpenNOWGameTile(kind: .add) {} }
                    labelled("add focused") { OpenNOWGameTile(kind: .add, focus: .focused) {} }
                }
                .padding(10)
            }
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, padding: 8) {
                VStack(spacing: 4) {
                    OpenNOWListRow(title: "Account", summary: "Sign-in, storage, connected stores",
                                   systemImage: "person.crop.circle", iconTint: .violet, consoleFocus: .focused) {}
                    OpenNOWListRow(title: "Stream", summary: "Resolution, codec, HDR, region",
                                   systemImage: "play.rectangle", iconTint: .focus, consoleFocus: .parked) {}
                    OpenNOWListRow(title: "Input", summary: "Mouse, keyboard, touch, controller",
                                   systemImage: "keyboard", accessory: .value("2 connected"), iconTint: .mint) {}
                    OpenNOWListRow(title: "Advanced", systemImage: "flask", iconTint: .advanced) {}
                }
            }
            HStack(spacing: 16) {
                Toggle("Console switch", isOn: $consoleToggle).labelsHidden().toggleStyle(.openNowSwitchOnly)
                Toggle("Console switch off", isOn: .constant(false)).labelsHidden().toggleStyle(.openNowSwitchOnly)
                OpenNOWSegmented(selection: $consoleSegment, options: [30, 60, 120].map {
                    OpenNOWOption(value: $0, label: "\($0) FPS")
                }, accessibilityLabel: "Frame rate")
            }
            OpenNOWWrapLayout(spacing: 14) {
                ForEach(ControllerButton.allCases) { button in
                    ControllerGlyph(button: button, size: 26)
                }
            }
            OpenNOWHintGroup(hints: [OpenNOWHint(.x, "Edit tile"), OpenNOWHint(.a, "Details")])
            OpenNOWConsoleNavPill(selection: .home, showsShoulderGlyphs: true, onSelect: { _ in }, onTouchMode: {})
            ConsoleStatusChip(region: "Automatic region", battery: 12, now: Date(timeIntervalSince1970: 0))
            Button("Open side sheet") { sideSheetOpen = true }
                .buttonStyle(.openNowSecondary)
        }
        .environment(\.openNowShellMode, .console)
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.openNow.shelfHeading)
                .foregroundStyle(theme.label)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// The same control once per pinned state, each captioned.
    private func states<Content: View>(@ViewBuilder _ content: @escaping (PinnedState) -> Content) -> some View {
        OpenNOWWrapLayout(spacing: 14, rowPitch: 0) {
            ForEach(PinnedState.allCases) { state in
                labelled(state.label) {
                    content(state)
                        .environment(\.openNowInteractionPreview, state.preview)
                        .disabled(state == .disabled)
                }
            }
        }
    }

    private func labelled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .openNowOverline()
                .foregroundStyle(theme.textMuted)
            content()
        }
        .padding(.bottom, 6)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.openNow.caption).foregroundStyle(theme.textMuted)
    }
}
#endif
