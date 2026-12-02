import SwiftUI
#if canImport(Charts)
import Charts
#endif

/// S9 — the post-session report.
///
/// Its job is to turn "it felt laggy" into something a person can act on. That means three things
/// in order: a single score they can react to, the measurements behind it, and named suggestions.
/// Everything is derived — nothing here is invented to fill space.
struct SessionReportView: View {
    let report: SessionReport
    var onReportProblem: (() -> Void)? = nil
    let onDismiss: (Bool) -> Void

    @Environment(\.openNowTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var dontShowAgain = false
    @State private var ringProgress: Double = 0

    /// The latency chart's unit, shown on its value axis.
    static let latencyAxisUnit = "ms"

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: OpenNOWSpacing.xl) {
                    titleBlock
                    scorePanel
                    if report.showsTrendChart { trendSection }
                    measurementsSection
                    if let delivery = report.frameDelivery { frameDeliverySection(delivery) }
                    if !report.downgrades.isEmpty { findingsSection("What happened", report.downgrades) }
                    findingsSection("Suggestions", report.recommendations)
                    footerControls
                }
                .padding(.horizontal, OpenNOWSpacing.gutter(horizontalSizeClass))
                .padding(.top, 4)
                .padding(.bottom, OpenNOWSpacing.xl)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
        }
        .background(theme.shell.ignoresSafeArea())
        .presentationBackground(theme.shell)
        .task {
            guard !reduceMotion else { ringProgress = Double(report.score) / 100; return }
            withAnimation(.easeOut(duration: 0.8)) {
                ringProgress = Double(report.score) / 100
            }
        }
    }

    // MARK: Header

    /// Desktop's "SESSION COMPLETE" overline and Done, pinned while the report scrolls.
    private var topBar: some View {
        HStack(spacing: 12) {
            Text("Session complete")
                .openNowOverline(12, lineLimit: 2)
                // Mint only reads on dark; light uses the darkened status green.
                .foregroundStyle(colorScheme == .light ? theme.successText : theme.mint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button {
                onDismiss(dontShowAgain)
            } label: {
                Text("Done")
                    .font(.openNow.button)
                    .foregroundStyle(theme.focus)
                    .padding(.horizontal, 8)
                    .frame(minWidth: OpenNOWSpacing.hitTarget, minHeight: OpenNOWSpacing.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .openNowInteractive(RoundedRectangle(cornerRadius: OpenNOWRadius.control, style: .continuous))
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, OpenNOWSpacing.gutter(horizontalSizeClass))
        .padding(.top, 16)
        .padding(.bottom, 4)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(report.gameTitle)
                .font(.openNow.heroTitle)
                .tracking(OpenNOWTracking.heroTitle)
                .foregroundStyle(theme.label)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Played for \(durationLabel) · \(report.networkKind.label)")
                .font(.openNow.body)
                .foregroundStyle(theme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Score

    private var scorePanel: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: OpenNOWSpacing.lg))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        return OpenNOWGlassPanel(radius: OpenNOWRadius.card, strong: true, padding: OpenNOWSpacing.lg) {
            layout {
                scoreRing
                VStack(alignment: .leading, spacing: 6) {
                    // The ring's value already reads the rating.
                    Text(report.rating.label)
                        .font(.openNow.sheetTitle)
                        .tracking(OpenNOWTracking.sheetTitle)
                        .foregroundStyle(theme.label)
                        .accessibilityHidden(true)
                    if report.limitedData {
                        Label {
                            Text("This session was too short to measure properly, so treat the score as a rough reading.")
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .font(.openNow.caption)
                        .foregroundStyle(theme.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var scoreRing: some View {
        ZStack {
            Circle()
                .stroke(theme.raisedStrong, lineWidth: 8)
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(ringTint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(report.score)")
                .font(OpenNOWFont.nunito(36, .black, relativeTo: .largeTitle))
                .foregroundStyle(theme.label)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 14)
        }
        .frame(width: 104, height: 104)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Session quality")
        .accessibilityValue("\(report.score) out of 100, \(report.rating.label)")
    }

    private var ringTint: Color {
        report.rating.qualityLevel.tint(theme) ?? theme.focus
    }

    private var durationLabel: String {
        let hours = report.durationSeconds / 3_600
        let minutes = (report.durationSeconds % 3_600) / 60
        if hours > 0 { return "\(hours) hr \(minutes) min" }
        if minutes > 0 { return "\(minutes) min" }
        return "\(report.durationSeconds) sec"
    }

    // MARK: Trend

    private var trendSection: some View {
        section("Latency over time") {
            #if canImport(Charts)
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, strong: true, padding: 14) {
                Chart(report.trend) { point in
                    AreaMark(
                        x: .value("Time", point.offsetSeconds),
                        y: .value("Latency", point.pingMs)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [theme.focus.opacity(0.28), theme.focus.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    LineMark(
                        x: .value("Time", point.offsetSeconds),
                        y: .value("Latency", point.pingMs)
                    )
                    .foregroundStyle(theme.focus)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.monotone)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(theme.seamSoft)
                        AxisValueLabel {
                            if let ms = value.as(Int.self) {
                                Text("\(ms)").font(axisFont).foregroundStyle(theme.textMuted)
                            }
                        }
                    }
                }
                .chartYAxisLabel(position: .top, alignment: .leading) {
                    Text(Self.latencyAxisUnit).font(axisFont).foregroundStyle(theme.textMuted)
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisValueLabel {
                            if let seconds = value.as(Int.self) {
                                Text("\(seconds / 60)m").font(axisFont).foregroundStyle(theme.textMuted)
                            }
                        }
                    }
                }
                .frame(height: 132)
                // The axis labels share 132 pt; past this size they overlap. VoiceOver reads the
                // chart's summary instead.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .accessibilityLabel("Latency over the session, in milliseconds")
                .accessibilityValue(trendAccessibilitySummary)
            }
            #endif
        }
    }

    private var axisFont: Font { OpenNOWFont.mono(11, bold: false, relativeTo: .caption2) }

    private var trendAccessibilitySummary: String {
        guard let first = report.trend.first, let last = report.trend.last else { return "No data" }
        let peak = report.trend.max { $0.pingMs < $1.pingMs }?.pingMs ?? last.pingMs
        return "Started at \(first.pingMs) milliseconds, peaked at \(peak), ended at \(last.pingMs)."
    }

    // MARK: Measurements

    private var measurementsSection: some View {
        section("Measurements") {
            // One panel: the panel styles each view of a multi-view builder separately.
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, strong: true) { VStack(spacing: 0) {
                if let avg = report.averagePingMs {
                    measurementRow(
                        "Latency",
                        primary: "\(avg) ms",
                        secondary: report.peakPingMs.map { "peak \($0) ms" },
                        level: StreamQuality.latency(avg)
                    )
                }
                if let loss = report.packetLossPercent {
                    measurementRow(
                        "Packet loss",
                        primary: String(format: "%.1f%%", loss),
                        secondary: report.peakPacketLossPercent.map { String(format: "peak %.1f%%", $0) },
                        level: StreamQuality.packetLoss(loss)
                    )
                }
                if let jitter = report.averageJitterMs {
                    measurementRow(
                        "Jitter",
                        primary: String(format: "%.1f ms", jitter),
                        secondary: nil,
                        level: StreamQuality.jitter(jitter)
                    )
                }
                if let fps = report.averageFps {
                    measurementRow(
                        "Frame rate",
                        primary: String(format: "%.0f fps", fps),
                        secondary: report.lowestFps.map { "low \($0) fps" },
                        level: StreamQuality.frameRate(fps, targetFps: report.targetFps)
                    )
                }
                if let decode = report.averageDecodeMs {
                    measurementRow(
                        "Decode",
                        primary: String(format: "%.1f ms", decode),
                        secondary: report.peakDecodeMs.map { String(format: "peak %.1f ms", $0) },
                        level: StreamQuality.decode(decode, targetFps: report.targetFps, actualFps: report.averageFps)
                    )
                }
                if let bitrate = report.averageBitrateKbps {
                    measurementRow(
                        "Bitrate",
                        primary: String(format: "%.1f Mb/s", Double(bitrate) / 1_000),
                        secondary: report.peakBitrateKbps.map { String(format: "peak %.1f Mb/s", Double($0) / 1_000) },
                        level: .good
                    )
                }
                measurementRow(
                    "Resolution",
                    primary: report.deliveredResolution ?? report.requestedResolution,
                    secondary: deliveredDiffersFromRequest ? "asked for \(report.requestedResolution)" : nil,
                    level: deliveredDiffersFromRequest ? .fair : .good,
                    showsDivider: false
                )
            } }
        }
    }

    /// Which stage the missing frames were lost at, so a rough session says where to look.
    private func frameDeliverySection(_ delivery: SessionFrameDelivery) -> some View {
        func seconds(_ count: Int) -> String { "\(count) s" }
        func level(_ count: Int) -> StreamQualityLevel {
            count * 20 > delivery.seconds ? .poor : (count > 0 ? .fair : .good)
        }
        return section("Frame delivery") {
            // One panel: the panel styles each view of a multi-view builder separately.
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, strong: true) { VStack(spacing: 0) {
                measurementRow("At full rate", primary: seconds(delivery.steady),
                    secondary: "of \(delivery.seconds) s", level: .good)
                measurementRow("Fewer frames arrived", primary: seconds(delivery.arrivedShort),
                    secondary: delivery.arrivedShortWithLoss > 0 ? "\(delivery.arrivedShortWithLoss) s with packet loss" : nil,
                    level: level(delivery.arrivedShort))
                measurementRow("Lost in decoding", primary: seconds(delivery.decodeShort), secondary: nil,
                    level: level(delivery.decodeShort))
                measurementRow("Lost at display", primary: seconds(delivery.displayShort),
                    secondary: delivery.averageDisplayedFps.map { String(format: "shown %.0f fps", $0) },
                    level: level(delivery.displayShort))
                if let silences = delivery.networkSilences {
                    measurementRow("Network silences", primary: "\(silences)",
                        secondary: String(format: "30 ms or more · longest %.0f ms", delivery.longestNetworkSilenceMs),
                        level: silences > 0 ? .fair : .good)
                }
                if let arrived = delivery.arrived {
                    measurementRow("Stutters from the decoder", primary: "\(arrived.longGaps)",
                        secondary: String(format: "longest gap %.0f ms", arrived.longestGapMs),
                        level: arrived.longGaps > 0 ? .fair : .good)
                }
                if let shown = delivery.shown {
                    measurementRow("Stutters on screen", primary: "\(shown.longGaps)",
                        secondary: String(format: "longest gap %.0f ms", shown.longestGapMs),
                        level: shown.longGaps > 0 ? .fair : .good)
                }
                if let arrived = delivery.arrived {
                    measurementRow("Frames never shown", primary: "\(arrived.replaced)",
                        secondary: delivery.averageReceiveBufferMs.map { String(format: "buffered %.0f ms", $0) },
                        level: arrived.replaced > 0 ? .fair : .good)
                }
                if delivery.hasReceiverCounters {
                    measurementRow("Freezes", primary: "\(delivery.freezes)",
                        secondary: "\(delivery.framesDropped) frames dropped", level: level(delivery.freezes))
                    measurementRow("Keyframe requests", primary: "\(delivery.keyframeRequests)",
                        secondary: "\(delivery.resendRequests) resends", level: .good)
                }
                if let after = report.frameDeliveryAfterReturn, after.cadenceSeconds > 0 {
                    stutterRateRow("Before leaving the app",
                        shown: (delivery.shown?.longGaps ?? 0) - (after.shown?.longGaps ?? 0),
                        arrived: (delivery.arrived?.longGaps ?? 0) - (after.arrived?.longGaps ?? 0),
                        seconds: delivery.cadenceSeconds - after.cadenceSeconds)
                    stutterRateRow(report.timesAway == 1 ? "After returning" : "After returning (\(report.timesAway) times away)",
                        shown: after.shown?.longGaps ?? 0, arrived: after.arrived?.longGaps ?? 0,
                        seconds: after.cadenceSeconds)
                }
                if report.reconnects > 0 {
                    measurementRow("Stream reconnects", primary: "\(report.reconnects)", secondary: nil, level: .fair)
                }
                if let shown = delivery.shown, shown.ticks > 0, delivery.cadenceSeconds > 0 {
                    measurementRow("Display clock",
                        primary: String(format: "%.0f Hz", Double(shown.ticks) / Double(delivery.cadenceSeconds)),
                        secondary: String(format: "%d late · longest gap %.0f ms", shown.lateTicks, shown.longestTickGapMs),
                        level: shown.lateTicks > 0 ? .fair : .good)
                }
                if let shown = delivery.shown, shown.draws > 0 {
                    measurementRow("Drawing a frame",
                        primary: String(format: "%.1f ms", shown.drawMs / Double(shown.draws)),
                        secondary: String(format: "worst %.0f ms", shown.longestDrawMs),
                        level: shown.longestDrawMs >= 8 ? .fair : .good)
                }
                if let after = report.frameDeliveryAfterReturn, let afterPing = after.averagePingMs,
                   let allPing = delivery.averagePingMs {
                    measurementRow("Latency after returning", primary: "\(afterPing) ms",
                        secondary: "whole session \(allPing) ms", level: afterPing > allPing + 20 ? .fair : .good)
                }
                if !delivery.routes.isEmpty {
                    measurementRow("Network route", primary: delivery.routes.count == 1 ? "unchanged" : "\(delivery.routes.count - 1) switches",
                        secondary: delivery.routes.last, level: delivery.routes.count == 1 ? .good : .fair)
                }
                if let shown = delivery.shown, shown.heldBack > 0 {
                    measurementRow("Frames held back by the display", primary: "\(shown.heldBack)",
                        secondary: report.frameDeliveryAfterReturn?.shown.map { "\($0.heldBack) after returning" },
                        level: .fair)
                }
                if let raised = report.frameDeliveryRaisedLatency, raised.cadenceSeconds > 0 {
                    stutterRateRow("While latency was normal",
                        shown: (delivery.shown?.longGaps ?? 0) - (raised.shown?.longGaps ?? 0),
                        arrived: (delivery.arrived?.longGaps ?? 0) - (raised.arrived?.longGaps ?? 0),
                        seconds: delivery.cadenceSeconds - raised.cadenceSeconds)
                    stutterRateRow(raised.averagePingMs.map { "While latency was raised (\($0) ms)" } ?? "While latency was raised",
                        shown: raised.shown?.longGaps ?? 0, arrived: raised.arrived?.longGaps ?? 0,
                        seconds: raised.cadenceSeconds)
                }
                measurementRow("Codec", primary: report.deliveredCodec ?? report.requestedCodec,
                    secondary: delivery.renderer, level: .good, showsDivider: false)
            } }
        }
    }

    /// Stutters a minute over one stretch of the session, so two stretches of different length
    /// can be compared.
    @ViewBuilder
    private func stutterRateRow(_ title: String, shown: Int, arrived: Int, seconds: Int) -> some View {
        if seconds > 0 {
            let perMinute = 60.0 / Double(seconds)
            measurementRow(title, primary: String(format: "%.1f stutters/min", Double(shown) * perMinute),
                secondary: String(format: "from the decoder %.1f/min · %d s", Double(arrived) * perMinute, seconds),
                level: shown > 0 ? .fair : .good)
        }
    }

    private var deliveredDiffersFromRequest: Bool {
        guard let delivered = report.deliveredResolution else { return false }
        return StreamSessionReportAccumulator.normalizedResolutionLabel(delivered) != report.requestedResolution
    }

    /// A reading: its name, with the comparison under it in mono, and the value trailing in
    /// `monoValue`. At accessibility sizes the value moves under the name.
    @ViewBuilder
    private func measurementRow(
        _ title: String,
        primary: String,
        secondary: String?,
        level: StreamQualityLevel,
        showsDivider: Bool = true
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: OpenNOWSpacing.md))
        VStack(spacing: 0) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.openNow.body)
                        .foregroundStyle(theme.label)
                    if let secondary {
                        Text(secondary)
                            .font(OpenNOWFont.mono(12, bold: false, relativeTo: .caption))
                            .foregroundStyle(theme.textMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    // Colour is never the only signal — a glyph carries the same reading for
                    // anyone using Differentiate Without Color.
                    if let glyph = level.glyph {
                        Image(systemName: glyph)
                            .font(.caption2)
                    }
                    Text(primary)
                        .font(.openNow.monoValue)
                }
                .foregroundStyle(level.tint(theme) ?? theme.label)
            }
            .padding(.horizontal, OpenNOWSpacing.rowInsetH(horizontalSizeClass))
            .padding(.vertical, 11)
            .frame(minHeight: OpenNOWSpacing.hitTarget)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue([primary, secondary, level == .good ? nil : level.label]
                .compactMap { $0 }
                .joined(separator: ", "))

            if showsDivider {
                OpenNOWRowDivider()
            }
        }
    }

    // MARK: Findings

    private func findingsSection(_ title: String, _ findings: [SessionReportFinding]) -> some View {
        section(title) {
            OpenNOWGlassPanel(radius: OpenNOWRadius.card, strong: true, padding: OpenNOWSpacing.lg) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(findings) { finding in
                        HStack(alignment: .top, spacing: OpenNOWSpacing.md) {
                            Image(systemName: finding.kind == .warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(finding.kind == .warning ? theme.warningText : theme.focus)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(finding.title)
                                    .font(.openNow.rowTitle)
                                    .foregroundStyle(theme.label)
                                Text(finding.detail)
                                    .font(.openNow.caption)
                                    .foregroundStyle(theme.textMuted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            OpenNOWSectionHeader(title)
                .padding(.horizontal, 4)
            content()
        }
    }

    // MARK: Footer

    private var footerControls: some View {
        VStack(spacing: OpenNOWSpacing.md) {
            if let onReportProblem {
                Button {
                    onReportProblem()
                } label: {
                    Label("Report a Problem", systemImage: "ladybug")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.openNowSecondary)
            }

            Toggle(isOn: $dontShowAgain) {
                Text("Don't show this after every session")
                    .font(.openNow.body)
                    .foregroundStyle(theme.label)
            }
            .toggleStyle(.openNow)
        }
    }
}
