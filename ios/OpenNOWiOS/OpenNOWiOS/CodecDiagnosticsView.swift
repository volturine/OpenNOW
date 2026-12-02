import SwiftUI
import VideoToolbox

/// What this device can actually decode, and why a codec choice may not have been honoured.
///
/// The probe already existed and fed the launch resolver silently. Showing it turns "AV1 keeps
/// switching to H.265 and I don't know why" into a screen that answers the question — and gives a
/// bug report something concrete to quote.
struct CodecDiagnosticsView: View {
    @Environment(\.openNowTheme) private var theme

    private let report = NativeStreamCodecProbe.report()
    @State private var summaryCopied = false

    var body: some View {
        OpenNOWForm {
            ForEach(NativeStreamVideoCodec.allCases, id: \.self) { codec in
                if let capability = report.capability(for: codec) {
                    Section {
                        verdictRow(capability)
                        checkRow(
                            "Hardware decoder",
                            passed: capability.videoToolboxHardwareDecode,
                            detail: capability.videoToolboxHardwareDecode
                                ? "VideoToolbox reports hardware support"
                                : "No hardware path — software decoding is too slow to stream"
                        )
                        checkRow(
                            "WebRTC support",
                            passed: capability.webRTCSupported,
                            detail: capability.webRTCSupported
                                ? "The decoder factory offers this codec"
                                : "The bundled WebRTC build does not offer this codec"
                        )
                        if !capability.webRTCProfileSummary.isEmpty {
                            LabeledContent("Profiles") {
                                Text(capability.webRTCProfileSummary.joined(separator: ", "))
                                    .font(OpenNOWFont.mono(13, bold: false, relativeTo: .footnote))
                                    // A long list stacks under the label, where it reads from the left.
                                    .multilineTextAlignment(.leading)
                            }
                        }
                    } header: {
                        OpenNOWSectionHeader(codec.rawValue.uppercased())
                    } footer: {
                        OpenNOWFormFooter { Text(explanation(for: capability)) }
                    }
                }
            }

            Section {
                LabeledContent("Device", value: OpenNOWPlatform.modelIdentifier)
                LabeledContent("Chosen for auto", value: report.launchSafeCodec(preferred: "Auto").rawValue.uppercased())
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = report.summary
                    #endif
                    summaryCopied = true
                    Haptics.success()
                } label: {
                    Label(summaryCopied ? "Copied" : "Copy Probe Summary",
                          systemImage: summaryCopied ? "checkmark" : "doc.on.doc")
                }
            } header: {
                OpenNOWSectionHeader("Result")
            } footer: {
                OpenNOWFormFooter("H.264 only needs WebRTC support because every device that runs iOS 16 decodes it in hardware. H.265 and AV1 need both checks to pass, because a software fallback would drop frames rather than degrade gracefully.")
            }
        }
        .navigationTitle("Decoders")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func verdictRow(_ capability: NativeStreamCodecCapability) -> some View {
        HStack {
            Text("Usable for streaming")
                .font(.openNow.rowTitle)
                .foregroundStyle(theme.label)
            Spacer(minLength: OpenNOWSpacing.md)
            verdictBadge(capability.launchSafe)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(capability.codec.rawValue.uppercased()) usable for streaming")
        .accessibilityValue(capability.launchSafe ? "Yes" : "No")
    }

    private func checkRow(_ title: String, passed: Bool, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: OpenNOWSpacing.md) {
            Image(systemName: passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(passed ? theme.successText : theme.textMuted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.openNow.rowTitle)
                    .foregroundStyle(theme.label)
                Text(detail)
                    .font(.openNow.caption)
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(passed ? "passed" : "failed"). \(detail)")
    }

    /// Yes or No as a status badge: `successText` or `dangerText` on a 12 % wash of itself.
    private func verdictBadge(_ usable: Bool) -> some View {
        let color = usable ? theme.successText : theme.dangerText
        return HStack(spacing: 6) {
            Image(systemName: usable ? "checkmark" : "xmark")
                .font(.system(size: 11, weight: .bold))
                .accessibilityHidden(true)
            Text(usable ? "Yes" : "No")
                .openNowOverline(12)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 1))
        .fixedSize()
    }

    private func explanation(for capability: NativeStreamCodecCapability) -> String {
        if capability.launchSafe {
            return "Selecting \(capability.codec.rawValue.uppercased()) in Settings will be honoured."
        }
        if !capability.webRTCSupported {
            return "Selecting \(capability.codec.rawValue.uppercased()) falls back to H.264 at launch."
        }
        return "\(capability.codec.rawValue.uppercased()) is offered by WebRTC but has no hardware decoder here, so it falls back to H.264 rather than dropping frames."
    }
}
