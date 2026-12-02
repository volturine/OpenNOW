import SwiftUI
import GameController
import UIKit

// MARK: - Buttons and glyph sources

/// The controller buttons console mode names in hints and on the nav pill (`InputPromptIcons.qml`).
enum ControllerButton: String, CaseIterable, Identifiable {
    case a, b, x, y
    case lb, rb, lt, rt
    case menu, view, guide

    var id: String { rawValue }

    /// What VoiceOver and the large content viewer call the button.
    var spokenName: String {
        switch self {
        case .a, .b, .x, .y, .lb, .rb, .lt, .rt: return rawValue.uppercased()
        case .menu: return "Menu"
        case .view: return "View"
        case .guide: return "Guide"
        }
    }

    /// The bundled Kenney Input Prompts glyph (Xbox Series, CC0), used when the controller gives
    /// no SF Symbol of its own.
    var kenneyAsset: String {
        "Kenney" + rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// The matching element of an extended gamepad, whose `sfSymbolsName` names the glyph the
    /// system draws for that controller (a DualSense cross, an Xbox A).
    func element(in gamepad: GCExtendedGamepad) -> GCControllerElement? {
        switch self {
        case .a: return gamepad.buttonA
        case .b: return gamepad.buttonB
        case .x: return gamepad.buttonX
        case .y: return gamepad.buttonY
        case .lb: return gamepad.leftShoulder
        case .rb: return gamepad.rightShoulder
        case .lt: return gamepad.leftTrigger
        case .rt: return gamepad.rightTrigger
        case .menu: return gamepad.buttonMenu
        case .view: return gamepad.buttonOptions
        case .guide: return gamepad.buttonHome
        }
    }
}

/// The glyph each button draws: the current controller's SF Symbol where it has one, otherwise
/// the Kenney Xbox glyph (§1.7).
struct ControllerGlyphSet: Equatable {
    var symbols: [ControllerButton: String] = [:]

    /// Kenney glyphs for every button, for no controller or `--opennow-controller-preview`.
    static let kenney = ControllerGlyphSet()

    init(symbols: [ControllerButton: String] = [:]) {
        self.symbols = symbols
    }

    init(gamepad: GCExtendedGamepad) {
        var symbols: [ControllerButton: String] = [:]
        for button in ControllerButton.allCases {
            if let name = button.element(in: gamepad)?.sfSymbolsName, UIImage(systemName: name) != nil {
                symbols[button] = name
            }
        }
        self.symbols = symbols
    }

    enum Source: Equatable {
        case symbol(String)
        case asset(String)
    }

    func source(for button: ControllerButton) -> Source {
        symbols[button].map(Source.symbol) ?? .asset(button.kenneyAsset)
    }
}

private struct ControllerGlyphSetKey: EnvironmentKey {
    static let defaultValue = ControllerGlyphSet.kenney
}

extension EnvironmentValues {
    /// The glyphs of the controller driving console mode.
    var openNowControllerGlyphs: ControllerGlyphSet {
        get { self[ControllerGlyphSetKey.self] }
        set { self[ControllerGlyphSetKey.self] = newValue }
    }
}

// MARK: - Glyph

/// One controller button (`ControllerGlyph.qml`), tinted `face` as desktop draws its prompts,
/// with an optional label beside it in Nunito ExtraBold.
struct ControllerGlyph: View {
    let button: ControllerButton
    var label: String?
    var size: CGFloat = 22
    var textSize: CGFloat = 13
    /// The glyph's colour; `face` by default, `faceText` on a `face` fill (the primary action).
    var tint: Color?

    @Environment(\.openNowTheme) private var theme
    @Environment(\.openNowControllerGlyphs) private var glyphs

    var body: some View {
        HStack(spacing: 8) {
            glyph
            if let label {
                Text(label)
                    .font(OpenNOWFont.nunito(textSize, .extraBold, relativeTo: .footnote))
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.map { "\(button.spokenName), \($0)" } ?? button.spokenName)
    }

    private var glyph: some View {
        Group {
            switch glyphs.source(for: button) {
            case .symbol(let name):
                Image(systemName: name).resizable().scaledToFit()
            case .asset(let name):
                Image(name).renderingMode(.template).resizable().scaledToFit()
            }
        }
        .foregroundStyle(tint ?? theme.face)
        .frame(width: size, height: size)
    }
}

// MARK: - Hint bar

/// One button hint, such as "A Details".
struct OpenNOWHint: Equatable, Identifiable {
    let button: ControllerButton
    let label: String

    var id: String { "\(button.rawValue)-\(label)" }

    init(_ button: ControllerButton, _ label: String) {
        self.button = button
        self.label = label
    }
}

/// A row of hints. It drops the labels, and then the row, when there is not room for them.
struct OpenNOWHintGroup: View {
    let hints: [OpenNOWHint]

    @Environment(\.openNowConsoleMetrics) private var metrics

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(labelled: true)
            row(labelled: false)
            Color.clear.frame(width: 0, height: 0)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hints.map { "\($0.button.spokenName), \($0.label)" }.joined(separator: "; "))
    }

    private func row(labelled: Bool) -> some View {
        HStack(spacing: metrics.isPad ? 16 : 12) {
            ForEach(hints) { hint in
                ControllerGlyph(button: hint.button, label: labelled ? hint.label : nil,
                                size: metrics.glyphSize, textSize: metrics.hintTextSize)
            }
        }
        .fixedSize()
    }
}

/// The console's bottom row (`AppChrome.qml`): hints on the left and right and the nav pill
/// centred between them. The pill keeps the centre; each hint group gets what is left on its side.
struct OpenNOWHintBar<Center: View>: View {
    let leftHints: [OpenNOWHint]
    let rightHints: [OpenNOWHint]
    @ViewBuilder let center: () -> Center

    var body: some View {
        OpenNOWCentredRowLayout(spacing: 16) {
            OpenNOWHintGroup(hints: leftHints)
            center()
            OpenNOWHintGroup(hints: rightHints)
        }
    }
}

/// Three children: the middle one centred in the row at its ideal size, the first leading and the
/// last trailing, each offered the room between the middle one and its edge.
struct OpenNOWCentredRowLayout: Layout {
    var spacing: CGFloat = 16

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        let width = proposal.width ?? sizes.reduce(0) { $0 + $1.width } + spacing * 2
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let middle = subviews[1].sizeThatFits(.unspecified)
        let middleWidth = min(middle.width, bounds.width)
        let side = max(0, (bounds.width - middleWidth) / 2 - spacing)
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: middleWidth, height: middle.height))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
                          proposal: ProposedViewSize(width: side, height: bounds.height))
        subviews[2].place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing,
                          proposal: ProposedViewSize(width: side, height: bounds.height))
    }
}
