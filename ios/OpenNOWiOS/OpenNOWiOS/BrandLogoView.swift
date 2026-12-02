import SwiftUI
import UIKit

enum BrandAssets {
    static func logoImage() -> UIImage? {
        if let named = UIImage(named: "logo") {
            return named
        }
        if let path = Bundle.main.path(forResource: "logo", ofType: "png"),
           let fileImage = UIImage(contentsOfFile: path) {
            return fileImage
        }
        if let path = Bundle.main.path(forResource: "Logo", ofType: "png"),
           let fileImage = UIImage(contentsOfFile: path) {
            return fileImage
        }
        return nil
    }

    static func appIconImage() -> UIImage? {
        let iconDictionaries: [[String: Any]] = [
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]) ?? [:],
            (Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons~ipad") as? [String: Any]) ?? [:]
        ]
        for icons in iconDictionaries {
            guard let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
                  let files = primary["CFBundleIconFiles"] as? [String],
                  let iconName = files.last else {
                continue
            }
            if let image = UIImage(named: iconName) {
                return image
            }
        }
        return nil
    }
}

struct BrandLogoView: View {
    let size: CGFloat

    @Environment(\.openNowTheme) private var theme

    var body: some View {
        if let logo = BrandAssets.logoImage() {
            Image(uiImage: logo)
                .resizable()
                .renderingMode(.original)
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "bolt.fill")
                .font(.system(size: size * 0.6, weight: .medium))
                .foregroundStyle(theme.focus)
        }
    }
}

/// The brand lockup (`DesktopBrandLockup.qml`): the cloud mark (`res/brand/opennow-mark.png`,
/// 362 × 208), then "OpenNOW" in Nunito Black with −2 % tracking. Both scale with Dynamic Type.
/// VoiceOver reads it once, as the header "OpenNOW".
struct OpenNOWBrandLockup: View {
    var fontSize: CGFloat

    @Environment(\.openNowTheme) private var theme
    @ScaledMetric private var markHeight: CGFloat

    init(markHeight: CGFloat = 18, fontSize: CGFloat = 18) {
        self.fontSize = fontSize
        _markHeight = ScaledMetric(wrappedValue: markHeight, relativeTo: .headline)
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(decorative: "BrandMark")
                .resizable()
                .interpolation(.high)
                .aspectRatio(362.0 / 208.0, contentMode: .fit)
                .frame(height: markHeight)
            Text(verbatim: "OpenNOW")
                .font(OpenNOWFont.nunito(fontSize, .black, relativeTo: .headline))
                .tracking(-fontSize * 0.02)
                .foregroundStyle(theme.label)
                .lineLimit(1)
                // Shrinks rather than breaking mid-word at the largest text sizes.
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "OpenNOW"))
        .accessibilityAddTraits(.isHeader)
    }
}
